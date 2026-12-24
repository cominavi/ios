import SwiftUI
import UIKit

/// What the open catalog says about one plan circle: the name and space the
/// rows show (design §5.2.6, §5.4) and where it stands on the walking route
/// (§3.7).
struct SharedPlanCatalogCircle: Equatable, Sendable {
    /// A hall group in walking order: East 1–3, East 4–6, East 7, West.
    struct Hall: Hashable, Sendable {
        let order: Int
        let title: String
    }

    let wcID: Int
    let catalogCircleID: Int
    /// Full-width ASCII folded to half-width for display (§3.1).
    let name: String
    let penName: String?
    let genre: String?
    let day: Int
    let hall: Hall?
    /// The space as one token, "East A04a" or 「東A04a」.
    let space: String?
    let isWall: Bool
    let place: SharedPlanBoardPlace?
}

/// The catalog details of a plan's circles, loaded once per circle and kept
/// while the catalog stays open. A plan for another Comiket gets nothing
/// here, and its rows read "C105 circle" (§5.2.6).
@MainActor
@Observable
final class SharedPlanCatalogDirectory {
    private(set) var comiketNo: Int?
    private(set) var circles: [Int: SharedPlanCatalogCircle] = [:]
    private(set) var cuts: [Int: UIImage] = [:]
    /// The catalog days, 1-based, with their dates.
    private(set) var days: [Int: DateComponents] = [:]
    /// Whether a lookup in the open catalog has finished, found or not.
    private(set) var hasLookedUp = false

    @ObservationIgnored private var requested: Set<Int> = []
    @ObservationIgnored private var blockAreas: [Int: String]?
    /// The lookups under way. The directory owns them, not the screen that
    /// asked first: a screen that goes away does not end a lookup that
    /// others wait for.
    @ObservationIgnored private var lookups: [UUID: Task<Void, Never>] = [:]
    /// Weak, and compared as objects: nothing here keeps a replaced catalog
    /// open, and a new catalog can get the address of a released one.
    @ObservationIgnored private weak var source: CirclemsDataSource?
    @ObservationIgnored private var circleSearchCache: SharedPlanCircleSearch?
    @ObservationIgnored private weak var circleSearchSource: CirclemsDataSource?

    /// The walking-order place of every loaded circle, for the board.
    var places: [Int: SharedPlanBoardPlace] {
        circles.compactMapValues(\.place)
    }

    /// Whether the open catalog is this plan's Comiket.
    func covers(comiketNo: Int) -> Bool { self.comiketNo == comiketNo }

    /// Loads the circles not loaded yet, and returns when every circle asked
    /// for so far has its name. The circle cuts follow. Safe to call on every
    /// board change.
    func load(
        wcIDs: [Int],
        planComiketNo: Int,
        dataSource: CirclemsDataSource?
    ) async {
        guard let dataSource,
              dataSource.readiness == .ready,
              let catalog = dataSource.comiket as Comiket?,
              catalog.number == planComiketNo
        else { return }
        if source !== dataSource {
            source = dataSource
            lookups = [:]
            comiketNo = catalog.number
            circles = [:]
            cuts = [:]
            hasLookedUp = false
            requested = []
            blockAreas = nil
            days = Dictionary(
                catalog.days.map { ($0.dayIndex, $0.date) },
                uniquingKeysWith: { first, _ in first }
            )
        }
        let missing = wcIDs.filter { !requested.contains($0) }
        if !missing.isEmpty {
            requested.formUnion(missing)
            let id = UUID()
            lookups[id] = Task {
                await lookUp(missing, in: dataSource, catalog: catalog)
                lookups[id] = nil
            }
        }
        for lookup in Array(lookups.values) { await lookup.value }
    }

    private func lookUp(_ missing: [Int], in dataSource: CirclemsDataSource, catalog: Comiket) async {
        if blockAreas == nil {
            blockAreas = await dataSource.blockAreaNames()
        }
        let records = await dataSource.getCircles(publicCircleIDs: missing)
        let locations = (try? await dataSource.mapCatalog.bookmarkLocations(publicCircleIDs: missing)) ?? []
        let locationByWCID = Dictionary(
            locations.map { ($0.publicCircleID, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let tables = Set(locations.map { CatalogMapDayTable(day: $0.day, tableID: $0.tableID) })
        let tableCircles = (try? await dataSource.mapCatalog.circles(forTables: tables)) ?? [:]
        // Another catalog opened during the reads: these records are not its.
        guard source === dataSource else { return }

        var loaded = circles
        for wcID in missing {
            guard let record = records[wcID] else { continue }
            let location = locationByWCID[wcID]
            let blockName = record.blockId.flatMap { blockID in
                catalog.blocks.first { $0.externalBlockId == blockID }?.name
            }
            let table = location.flatMap {
                tableCircles[CatalogMapDayTable(day: $0.day, tableID: $0.tableID)]
            } ?? []
            let isCombinedAB = CatalogCirclePairing.isCombinedAB(table)
            let genre = table.first { $0.publicCircleID == wcID }?.genreName
            let day = record.day ?? location?.day ?? 0
            let hall = location.flatMap { location -> SharedPlanCatalogCircle.Hall? in
                guard let dayHall = catalog.days
                    .first(where: { $0.dayIndex == location.day })?
                    .halls.first(where: { $0.externalMapId == location.mapID })
                else { return nil }
                return SharedPlanCatalogCircle.Hall(
                    order: Self.walkingOrder(of: dayHall),
                    title: BigSightVenue.localizedHallName(for: dayHall)
                )
            }
            var space: String?
            if let blockName, let spaceNo = record.spaceNo, spaceNo > 0 {
                let code = ComiketSpaceAddress.spaceCode(
                    blockName: blockName,
                    spaceNumber: spaceNo,
                    subspace: record.spaceNoSub,
                    isCombinedAB: isCombinedAB
                )
                let address = location.flatMap { $0.resolvedHallName(in: catalog) }.map {
                    ComiketSpaceAddress(
                        day: day,
                        hallName: $0,
                        blockName: blockName,
                        spaceNumber: spaceNo,
                        subspace: record.spaceNoSub,
                        isCombinedAB: isCombinedAB
                    ).formatted(.short)
                } ?? code
                space = SharedPlanItemKey.displayName(address)
            }
            let isWall = record.blockId
                .flatMap { blockAreas?[$0] }
                .map(BigSightVenue.isWallArea) ?? false
            let place: SharedPlanBoardPlace? = if let blockID = record.blockId, day > 0 {
                SharedPlanBoardPlace(
                    day: day,
                    areaOrder: hall?.order ?? .max,
                    blockOrder: blockID,
                    spaceNo: record.spaceNo ?? 0,
                    spaceNoSub: record.spaceNoSub ?? 0
                )
            } else {
                nil
            }
            loaded[wcID] = SharedPlanCatalogCircle(
                wcID: wcID,
                catalogCircleID: record.id,
                name: SharedPlanItemKey.displayName(
                    record.circleName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                ),
                penName: record.penName.flatMap { $0.isEmpty ? nil : $0 },
                genre: genre.flatMap { $0.isEmpty ? nil : $0 },
                day: day,
                hall: hall,
                space: space,
                isWall: isWall,
                place: place
            )
        }
        circles = loaded
        hasLookedUp = true

        let found = missing.compactMap { loaded[$0] }
        Task { await loadCuts(of: found, in: dataSource) }
    }

    private func loadCuts(of circles: [SharedPlanCatalogCircle], in dataSource: CirclemsDataSource) async {
        for circle in circles {
            guard source === dataSource else { return }
            if let data = await dataSource.getCircleImage(circleId: circle.catalogCircleID),
               let image = UIImage(data: data),
               source === dataSource
            {
                cuts[circle.wcID] = image
            }
        }
    }

    /// East 1–3, East 4–6, East 7, then West and South: the order people
    /// walk the halls (§3.7).
    private static func walkingOrder(of hall: UFDSchema.DayHall) -> Int {
        switch BigSightVenue.kind(matching: "\(hall.name) \(hall.mapName)") {
        case .east123: 0
        case .east456: 1
        case .east7: 2
        case .west: 3
        case .south: 4
        case nil: 5
        }
    }

    /// Every circle of the open catalog for Add to Plan's search, read once
    /// per catalog.
    func circleSearch(dataSource: CirclemsDataSource?) async -> SharedPlanCircleSearch? {
        guard let dataSource, dataSource.readiness == .ready else { return nil }
        if let search = circleSearchCache, circleSearchSource === dataSource { return search }
        guard let catalog = dataSource.comiket as Comiket? else { return nil }
        let blocks = Dictionary(
            catalog.blocks.map { ($0.externalBlockId, $0.name) },
            uniquingKeysWith: { first, _ in first }
        )
        async let circleRecords = dataSource.getCircles()
        async let extensionRecords = dataSource.getCircleExtensions()
        let (records, extensions) = await (circleRecords, extensionRecords)
        let extensionsByID = Dictionary(
            extensions.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let entries = await Task.detached(priority: .userInitiated) {
            // A circle on both sides of a table is two records; it is one
            // result, under the a side, as in Explore.
            CatalogCirclePairing.groups(circles: records, extensionsByCircleID: extensionsByID)
                .compactMap { group -> SharedPlanCircleSearch.Entry? in
                guard let record = group.first,
                      let wcID = extensionsByID[record.id]?.WCId, wcID > 0
                else { return nil }
                return SharedPlanCircleSearch.Entry(
                    wcID: wcID,
                    day: record.day ?? 0,
                    blockName: record.blockId.flatMap { blocks[$0] } ?? "",
                    spaceNumber: record.spaceNo ?? 0,
                    subspace: record.spaceNoSub ?? 0,
                    isCombinedAB: group.count == 2,
                    name: record.circleName ?? "",
                    kana: record.circleKana,
                    penName: record.penName
                )
            }
        }.value
        let search = SharedPlanCircleSearch(entries: entries)
        circleSearchCache = search
        circleSearchSource = dataSource
        return search
    }

    /// The catalog record behind a plan circle, for the circle page.
    func catalogRecord(
        wcID: Int,
        dataSource: CirclemsDataSource?
    ) async -> CirclemsDataSchema.ComiketCircleWC? {
        guard let dataSource, dataSource.readiness == .ready else { return nil }
        return await dataSource.getCircle(publicCircleID: wcID)
    }

    /// "Sun, Aug 11" / 「8月11日(日)」 for a catalog day.
    func dateText(day: Int) -> String? {
        guard let components = days[day] else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Tokyo") ?? .current
        guard let date = calendar.date(from: DateComponents(
            year: components.year,
            month: components.month,
            day: components.day,
            hour: 12
        )) else { return nil }
        func format(_ template: String) -> String {
            let formatter = DateFormatter()
            formatter.timeZone = calendar.timeZone
            formatter.setLocalizedDateFormatFromTemplate(template)
            return formatter.string(from: date)
        }
        // Composed in the catalog, so Japanese gets full-width brackets:
        // "Sun, Aug 11", 「8月11日（日）」.
        let weekday = format("EEE")
        let monthDay = format("MMMd")
        return String(localized: "\(weekday), \(monthDay)", table: "SharedPlans", comment: "An event date: the weekday, then the month and day")
    }

    /// The event is over: it is a day after the catalog's last day in the
    /// venue's time zone. False when the days are unknown.
    func isPastLastDay(now: Date = EventClock.now) -> Bool {
        guard let last = days.values.max(by: { lhs, rhs in
            (lhs.year ?? 0, lhs.month ?? 0, lhs.day ?? 0) < (rhs.year ?? 0, rhs.month ?? 0, rhs.day ?? 0)
        }) else { return false }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = EventClock.venueTimeZone
        guard let start = calendar.date(from: DateComponents(year: last.year, month: last.month, day: last.day)),
              let end = calendar.date(byAdding: .day, value: 1, to: start)
        else { return false }
        return now >= end
    }

    /// The catalog day that is today in the venue's time zone, if any.
    func today(now: Date = EventClock.now) -> Int? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Tokyo") ?? .current
        let parts = calendar.dateComponents([.year, .month, .day], from: now)
        return days.first { _, date in
            date.year == parts.year && date.month == parts.month && date.day == parts.day
        }?.key
    }
}
