import CoreGraphics
import Foundation

struct GeographicCoordinate: Equatable, Sendable {
    let latitude: Double
    let longitude: Double
}

struct BigSightCampusScene: Equatable, Sendable {
    struct ID: Hashable, Sendable {
        let day: Int
        let mapIDs: [Int]
    }

    let id: ID
    let venues: [BigSightVenuePlacement]
    let connections: [BigSightCampusConnection]
    let openStreetMapFeatures: [BigSightOpenStreetMapFeature]
    let facilities: [BigSightFacilityLocation]
    let bounds: CGRect

    init(
        id: ID,
        venues: [BigSightVenuePlacement],
        connections: [BigSightCampusConnection],
        openStreetMapFeatures: [BigSightOpenStreetMapFeature] = [],
        facilities: [BigSightFacilityLocation] = [],
        bounds: CGRect
    ) {
        self.id = id
        self.venues = venues
        self.connections = connections
        self.openStreetMapFeatures = openStreetMapFeatures
        self.facilities = facilities
        self.bounds = bounds
    }

    /// The camera rotation that makes the physical Big Sight venue grid run
    /// horizontally and vertically. Prefer West Hall as the reference shown
    /// on the campus map, and remove catalog-only artwork flips first.
    var gridAlignedCameraRotation: CGFloat {
        guard let venue = venues.first(where: { $0.kind == .west }) ?? venues.first else {
            return 0
        }
        let physicalVenueRotation = venue.rotation - venue.scene.layoutRotation
        return MapCameraMath.nearestQuarterTurnEquivalent(-physicalVenueRotation)
    }
}

struct BigSightOpenStreetMapFeature: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case connectingBridge
        case footway
        case steps
    }

    let id: Int64
    let name: String
    let kind: Kind
    let coordinates: [GeographicCoordinate]
    let nodeIDs: [Int64]?
    let level: String?
    let isIndoor: Bool
    let isCovered: Bool

    init(
        id: Int64,
        name: String,
        kind: Kind,
        coordinates: [GeographicCoordinate],
        nodeIDs: [Int64]? = nil,
        level: String? = nil,
        isIndoor: Bool = false,
        isCovered: Bool = false
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.coordinates = coordinates
        self.nodeIDs = nodeIDs
        self.level = level
        self.isIndoor = isIndoor
        self.isCovered = isCovered
    }

    var points: [CGPoint] { coordinates.map(BigSightCampusLayout.project) }
}

enum BigSightMapIcon: String, CaseIterable, Sendable {
    struct VenueBadge: Equatable, Sendable {
        struct ColorComponents: Equatable, Sendable {
            let red: Double
            let green: Double
            let blue: Double
        }

        let japanese: String
        let english: String
        let color: ColorComponents
    }

    enum Accent: Equatable, Sendable {
        case ink
        case red
        case green
        case blue
        case amber
        case taupe
    }

    enum Backdrop: Equatable, Sendable {
        case standard
        case transitYellowCircle
        case venueBilingualBadge
    }

    case accessibleFacilities = "BigSightAccessibleFacilities"
    case aed = "BigSightAED"
    case babyCareRoom = "BigSightBabyCareRoom"
    case bus = "BigSightBus"
    case coinLockers = "BigSightCoinLockers"
    case conferenceTower = "BigSightConferenceTower"
    case convenienceStore = "BigSightConvenienceStore"
    case cosplayArea = "BigSightCosplayArea"
    case cosplayChanging = "BigSightCosplayChanging"
    case closedArea = "BigSightClosedArea"
    case eastHalls = "BigSightEastHalls"
    case elevator = "BigSightElevator"
    case entryGate = "BigSightEntryGate"
    case escalator = "BigSightEscalator"
    case firstAidRoom = "BigSightFirstAidRoom"
    case food = "BigSightFood"
    case infantFacilities = "BigSightInfantFacilities"
    case information = "BigSightInformation"
    case nursingRoom = "BigSightNursingRoom"
    case ostomateRestroom = "BigSightOstomateRestroom"
    case parking = "BigSightParking"
    case pharmacy = "BigSightPharmacy"
    case postBox = "BigSightPostBox"
    case prayerRoom = "BigSightPrayerRoom"
    case restroom = "BigSightRestroom"
    case smokingArea = "BigSightSmokingArea"
    case southHalls = "BigSightSouthHalls"
    case stairs = "BigSightStairs"
    case taxi = "BigSightTaxi"
    case ticketExchange = "BigSightTicketExchange"
    case train = "BigSightTrain"
    case atm = "BigSightATM"
    case waitingArea = "BigSightWaitingArea"
    case waterBus = "BigSightWaterBus"
    case westHalls = "BigSightWestHalls"
    case workspace = "BigSightWorkspace"

    var accent: Accent {
        switch self {
        case .aed, .closedArea, .eastHalls:
            .red
        case .firstAidRoom, .pharmacy, .southHalls:
            .green
        case .accessibleFacilities, .information, .westHalls:
            .blue
        case .bus, .taxi, .train, .waterBus:
            .amber
        case .conferenceTower:
            .taupe
        default:
            .ink
        }
    }

    var backdrop: Backdrop {
        switch self {
        case .eastHalls, .southHalls, .westHalls:
            .venueBilingualBadge
        case .bus, .taxi, .train, .waterBus:
            .transitYellowCircle
        default:
            .standard
        }
    }

    var assetName: String? {
        venueBadge == nil ? rawValue : nil
    }

    var venueBadge: VenueBadge? {
        switch self {
        case .eastHalls:
            VenueBadge(
                japanese: "東",
                english: "EAST",
                color: VenueBadge.ColorComponents(
                    red: 216.0 / 255.0,
                    green: 11.0 / 255.0,
                    blue: 42.0 / 255.0
                )
            )
        case .westHalls:
            VenueBadge(
                japanese: "西",
                english: "WEST",
                color: VenueBadge.ColorComponents(
                    red: 0,
                    green: 85.0 / 255.0,
                    blue: 157.0 / 255.0
                )
            )
        case .southHalls:
            VenueBadge(
                japanese: "南",
                english: "SOUTH",
                color: VenueBadge.ColorComponents(
                    red: 0,
                    green: 169.0 / 255.0,
                    blue: 58.0 / 255.0
                )
            )
        default:
            nil
        }
    }
}

struct BigSightFacilityLocation: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case conferenceTower
        case information
        case restroom
        case smokingArea
        case bus
        case taxi
        case train
        case convenienceStore
        case food
        case atm
        case firstAid
        case internationalDesk
        case entryGate
        case waitingArea
        case ticketExchange
        case elevator
        case escalator
        case stairs
        case cosplayArea
        case cosplayChanging
        case closedArea

        var icon: BigSightMapIcon {
            switch self {
            case .conferenceTower: .conferenceTower
            case .information, .internationalDesk: .information
            case .restroom: .restroom
            case .smokingArea: .smokingArea
            case .bus: .bus
            case .taxi: .taxi
            case .train: .train
            case .firstAid: .firstAidRoom
            case .elevator: .elevator
            case .escalator: .escalator
            case .convenienceStore: .convenienceStore
            case .food: .food
            case .atm: .atm
            case .entryGate: .entryGate
            case .waitingArea: .waitingArea
            case .ticketExchange: .ticketExchange
            case .stairs: .stairs
            case .cosplayArea: .cosplayArea
            case .cosplayChanging: .cosplayChanging
            case .closedArea: .closedArea
            }
        }

        /// What the place is, in a few words. A facility's callout shows it
        /// when the facility has no detail of its own.
        var title: String {
            switch self {
            case .conferenceTower: String(localized: "Building")
            case .information: String(localized: "Information")
            case .internationalDesk: String(localized: "International Desk")
            case .restroom: String(localized: "Restroom")
            case .smokingArea: String(localized: "Smoking Area")
            case .bus: String(localized: "Bus")
            case .taxi: String(localized: "Taxi")
            case .train: String(localized: "Station")
            case .convenienceStore: String(localized: "Convenience Store")
            case .food: String(localized: "Food")
            case .atm: String(localized: "ATM")
            case .firstAid: String(localized: "First Aid")
            case .entryGate: String(localized: "Entry / Exit")
            case .waitingArea: String(localized: "Waiting Area")
            case .ticketExchange: String(localized: "Ticket Exchange")
            case .elevator: String(localized: "Elevator")
            case .escalator: String(localized: "Escalator")
            case .stairs: String(localized: "Stairs")
            case .cosplayArea: String(localized: "Cosplay Area")
            case .cosplayChanging: String(localized: "Changing Room")
            case .closedArea: String(localized: "Closed Area")
            }
        }

        /// Landmarks and transport label from the campus overview on;
        /// services label only once the user zooms in.
        var labelsEarly: Bool {
            switch self {
            case .conferenceTower, .smokingArea, .bus, .taxi, .train, .closedArea: true
            default: false
            }
        }
    }

    let id: String
    let name: String
    let kind: Kind
    let coordinate: GeographicCoordinate
    /// Minor indoor services wait until the user has zoomed into the campus.
    let minimumZoom: CGFloat
    /// Upper cutoff for markers inside a calibrated venue footprint. Exterior
    /// facilities remain visible at detailed zoom so the map never loses
    /// nearby transport and campus infrastructure.
    let maximumZoom: CGFloat
    let detail: String?

    init(
        id: String,
        name: String,
        kind: Kind,
        coordinate: GeographicCoordinate,
        minimumZoom: CGFloat,
        maximumZoom: CGFloat = 24,
        detail: String? = nil
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.coordinate = coordinate
        self.minimumZoom = minimumZoom
        self.maximumZoom = maximumZoom
        self.detail = detail
    }

    var center: CGPoint { BigSightCampusLayout.project(coordinate) }

    /// The one line under the name in the facility's callout.
    var summary: String { detail ?? kind.title }
}

struct BigSightVenuePlacement: Identifiable, Equatable, Sendable {
    enum Kind: String, Sendable {
        case east123
        case east456
        case east7
        case west
        case south

        var displayName: String {
            switch self {
            case .east123: String(localized: "East 1–3")
            case .east456: String(localized: "East 4–6")
            case .east7: String(localized: "East 7")
            case .west: String(localized: "West Halls")
            case .south: String(localized: "South Halls")
            }
        }

        var icon: BigSightMapIcon {
            switch self {
            case .east123, .east456, .east7: .eastHalls
            case .west: .westHalls
            case .south: .southHalls
            }
        }
    }

    var id: Int { scene.id.mapID }

    let kind: Kind
    let scene: CatalogMapScene
    let coordinate: GeographicCoordinate
    let center: CGPoint
    let rotation: CGFloat
    let metersPerMapPoint: CGFloat
    let verticalMetersPerMapPoint: CGFloat
    /// Map units to campus coordinates for the venue as a whole: its
    /// bounds, its badge, the camera. Tables use `transform(for:)`.
    let transform: CGAffineTransform
    /// With the vector map, the registration's transform of each table.
    /// Nil with the raster map, which places every table by `transform`.
    let registeredTables: RegisteredVenueTables?

    init(
        kind: Kind,
        scene: CatalogMapScene,
        coordinate: GeographicCoordinate,
        center: CGPoint,
        rotation: CGFloat,
        metersPerMapPoint: CGFloat,
        verticalMetersPerMapPoint: CGFloat? = nil
    ) {
        self.kind = kind
        self.scene = scene
        self.coordinate = coordinate
        self.center = center
        self.rotation = rotation
        self.metersPerMapPoint = metersPerMapPoint
        self.verticalMetersPerMapPoint = verticalMetersPerMapPoint ?? metersPerMapPoint
        transform = CGAffineTransform.identity
            .translatedBy(x: center.x, y: center.y)
            .rotated(by: rotation)
            .scaledBy(x: metersPerMapPoint, y: self.verticalMetersPerMapPoint)
            .translatedBy(x: -scene.size.width / 2, y: -scene.size.height / 2)
        registeredTables = nil
    }

    /// A venue placed by the registration: `transform` is the campus
    /// transform of its main hall, and each table keeps its own.
    init(kind: Kind, scene: CatalogMapScene, transform: CGAffineTransform, registeredTables: RegisteredVenueTables) {
        self.kind = kind
        self.scene = scene
        self.transform = transform
        self.registeredTables = registeredTables
        center = CGPoint(x: scene.size.width / 2, y: scene.size.height / 2).applying(transform)
        coordinate = BigSightCampusLayout.coordinate(from: center)
        let frame = TablePlacementFrame(transform)
        rotation = frame.rotation
        metersPerMapPoint = frame.metersPerMapPoint
        verticalMetersPerMapPoint = frame.verticalMetersPerMapPoint
    }

    var bounds: CGRect {
        CGRect(origin: .zero, size: scene.size).applying(transform)
    }

    /// Whether the point lies on the venue's map. With the vector map, the
    /// map of any of its halls: their registrations differ a little at the
    /// map's edges.
    func contains(campusPoint: CGPoint) -> Bool {
        let rect = CGRect(origin: .zero, size: scene.size)
        return ([transform] + (registeredTables?.transforms ?? []))
            .contains { rect.contains(campusPoint.applying($0.inverted())) }
    }

    /// Map units to campus coordinates for one table: its registered hall's
    /// (or region's) transform on the vector map, else the venue's. Nil for
    /// a table the registration does not place, which the vector map does
    /// not draw.
    func transform(for tableID: CatalogMapTable.ID) -> CGAffineTransform? {
        guard let registeredTables else { return transform }
        return registeredTables.transform(for: tableID)
    }

    /// Whether the scene draws and hit-tests this table.
    func places(_ tableID: CatalogMapTable.ID) -> Bool {
        transform(for: tableID) != nil
    }

    /// Whether the table shows on `level` of the vector map. The raster map
    /// has no levels, so it shows every table.
    func shows(_ tableID: CatalogMapTable.ID, on level: Int) -> Bool {
        guard let registeredTables else { return true }
        return registeredTables.places(tableID, on: level)
    }

    /// The table under a campus point, with the point in map units. With
    /// the vector map, only a table on `level` (any level when nil).
    func table(atCampus point: CGPoint, level: Int? = nil) -> (table: CatalogMapTable, localPoint: CGPoint)? {
        guard let registeredTables else {
            let local = point.applying(transform.inverted())
            return scene.tables
                .first { CGRect(origin: $0.origin, size: scene.tableSize).contains(local) }
                .map { ($0, local) }
        }
        return registeredTables.table(atCampus: point, in: scene, level: level)
    }

    /// The table nearest a campus point (by the distance to its rectangle),
    /// with the point in that table's map units, so a space, a pin and the
    /// camera agree. With the raster map, every table shares the venue's
    /// frame.
    func nearestTable(toCampus point: CGPoint, level: Int? = nil) -> (table: CatalogMapTable, localPoint: CGPoint)? {
        guard let registeredTables else {
            let local = point.applying(transform.inverted())
            return WhereAmIResolver.nearestTable(to: local, in: scene).map { ($0, local) }
        }
        return registeredTables.nearestTable(toCampus: point, in: scene, level: level)
    }

    /// The table nearest a campus point of those that answer for `hall`,
    /// with the point in that table's map units; nil on the raster map or
    /// when none does.
    ///
    /// A table answers for the hall the catalog gives it to, and for a hall
    /// on the same floor that it reaches into: C109's block ハ is East 2's
    /// and stands across an open partition, in East 3. A table behind a wall
    /// does not reach into the hall, nor one on another floor.
    func nearestTable(
        toCampus point: CGPoint,
        in hall: VenueHallFootprints.Hall
    ) -> (table: CatalogMapTable, localPoint: CGPoint)? {
        guard let registeredTables else { return nil }
        return registeredTables.nearestTable(toCampus: point, in: scene) { table, group in
            if registeredTables.baseMapHallIDs[group] == hall.id { return true }
            return !Set(registeredTables.levelsByGroup[group]).isDisjoint(with: hall.levels)
                && reaches(table, into: hall.ring)
        }
    }

    /// Whether a table stands at least partly in the hall with this outline
    /// (campus metres), whichever hall the catalog gives it to. It does not
    /// compare floors.
    func reaches(_ table: CatalogMapTable, into ring: [CGPoint]) -> Bool {
        guard let transform = transform(for: table.id) else { return false }
        let rect = CGRect(origin: table.origin, size: scene.tableSize)
        return [
            CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY),
        ].contains { corner in
            let corner = corner.applying(transform)
            return PlanarGeometry.contains(ring, corner)
                && PlanarGeometry.distance(from: corner, toRing: ring) > Self.reachTolerance
        }
    }

    /// How far a corner must lie in a hall to reach into it, in metres. The
    /// registration may place a table at a wall up to 5 cm past it
    /// (`INSIDE_TOLERANCE_METERS` in `Tools/MapPreview/checks.py`).
    private static let reachTolerance: CGFloat = 0.1

    /// The map-unit rectangle that covers a campus polygon in the frame of
    /// every table: what a catalog query for those tables needs.
    func localBounds(ofCampus points: [CGPoint]) -> CGRect {
        let frames = registeredTables?.transforms ?? [transform]
        var bounds = CGRect.null
        for frame in frames {
            let inverse = frame.inverted()
            for point in points {
                bounds = bounds.union(CGRect(origin: point.applying(inverse), size: .zero))
            }
        }
        return bounds
    }
}

/// The rotation and the scales of a campus transform of map units: what a
/// sprite (circle artwork, a plan marker) needs to lie on its table. A
/// registration is close to a rotation and a scale, so the small shear it
/// may hold is left out.
struct TablePlacementFrame: Equatable {
    let rotation: CGFloat
    let metersPerMapPoint: CGFloat
    let verticalMetersPerMapPoint: CGFloat

    init(_ transform: CGAffineTransform) {
        rotation = atan2(transform.b, transform.a)
        metersPerMapPoint = hypot(transform.a, transform.b)
        verticalMetersPerMapPoint = hypot(transform.c, transform.d)
    }
}

/// The tables of a venue on the vector map, each with the campus transform
/// of its registered hall or region (`TableRegistration`).
struct RegisteredVenueTables: Equatable, Sendable {
    /// One per hall or region that holds tables of the venue, in campus
    /// coordinates.
    let transforms: [CGAffineTransform]
    /// The same, as the registration stores them (to longitude and latitude).
    let registrationTransforms: [TableRegistration.Transform]
    let groupByTable: [CatalogMapTable.ID: Int]
    /// The base map hall (`hall.e1`) of each group.
    let baseMapHallIDs: [String]
    /// The levels of each group's hall (`docs/design/map-vector.md`,
    /// "Levels"); level 1 for a hall the base map does not list.
    let levelsByGroup: [[Int]]

    init(
        scene: CatalogMapScene,
        registration: TableRegistration,
        hallLevels: [String: [Int]] = VenueLevels.bundledHallLevels
    ) {
        var transforms: [CGAffineTransform] = []
        var registrationTransforms: [TableRegistration.Transform] = []
        var halls: [String] = []
        // Keyed by hall too: two halls under one roof may share a transform
        // (C108 West 1 and 2), yet each label must stay in its own hall.
        struct Key: Hashable {
            let areaID: Int
            let transform: TableRegistration.Transform
        }
        var indexByKey: [Key: Int] = [:]
        var groupByTable: [CatalogMapTable.ID: Int] = [:]
        for table in scene.tables {
            guard let hall = registration.hall(for: table, mapID: scene.id.mapID) else { continue }
            let registered = hall.transform(blockName: table.blockName, spaceNumber: table.id.spaceNumber)
            let index: Int
            let key = Key(areaID: hall.areaID, transform: registered)
            if let existing = indexByKey[key] {
                index = existing
            } else {
                index = transforms.count
                indexByKey[key] = index
                transforms.append(registered.campusTransform)
                registrationTransforms.append(registered)
                halls.append(hall.baseMapHallID)
            }
            groupByTable[table.id] = index
        }
        self.transforms = transforms
        self.registrationTransforms = registrationTransforms
        self.groupByTable = groupByTable
        baseMapHallIDs = halls
        levelsByGroup = halls.map { hallLevels[$0] ?? [VenueStyleFilter.defaultLevel] }
    }

    var isEmpty: Bool { groupByTable.isEmpty }

    func transform(for tableID: CatalogMapTable.ID) -> CGAffineTransform? {
        groupByTable[tableID].map { transforms[$0] }
    }

    /// The levels of the table's hall, or nil for a table it does not place.
    func levels(for tableID: CatalogMapTable.ID) -> [Int]? {
        groupByTable[tableID].map { levelsByGroup[$0] }
    }

    /// Whether the table is drawn on `level`; every placed table is when
    /// `level` is nil.
    func places(_ tableID: CatalogMapTable.ID, on level: Int?) -> Bool {
        guard let group = groupByTable[tableID] else { return false }
        guard let level else { return true }
        return levelsByGroup[group].contains(level)
    }

    /// The group that holds the most tables: the venue's main hall.
    var mainTransform: CGAffineTransform? {
        let counts = Dictionary(grouping: groupByTable.values, by: { $0 }).mapValues(\.count)
        guard let main = counts.max(by: { ($0.value, -$0.key) < ($1.value, -$1.key) })?.key else { return nil }
        return transforms[main]
    }

    /// The table under a campus point, of the tables on `level` (every
    /// level when nil): a hall above another hides the one below. Where the
    /// tables of two regions or halls overlap a little, the one whose centre
    /// is nearest.
    func table(
        atCampus point: CGPoint,
        in scene: CatalogMapScene,
        level: Int? = nil
    ) -> (table: CatalogMapTable, localPoint: CGPoint)? {
        let locals = transforms.map { point.applying($0.inverted()) }
        var best: (table: CatalogMapTable, localPoint: CGPoint, distance: CGFloat)?
        for table in scene.tables {
            guard let group = groupByTable[table.id], isGroup(group, on: level) else { continue }
            let rect = CGRect(origin: table.origin, size: scene.tableSize)
            let local = locals[group]
            guard rect.contains(local) else { continue }
            let distance = hypot(local.x - rect.midX, local.y - rect.midY)
            if distance < best?.distance ?? .infinity {
                best = (table, local, distance)
            }
        }
        return best.map { ($0.table, $0.localPoint) }
    }

    /// The table whose rectangle is nearest a campus point, in metres, with
    /// the point in that table's frame.
    func nearestTable(
        toCampus point: CGPoint,
        in scene: CatalogMapScene,
        level: Int? = nil
    ) -> (table: CatalogMapTable, localPoint: CGPoint)? {
        // On a table, the table a tap takes there, also where two overlap.
        if let hit = table(atCampus: point, in: scene, level: level) { return hit }
        return nearestTable(toCampus: point, in: scene) { _, group in isGroup(group, on: level) }
    }

    /// The table nearest a campus point of those that `includes` takes, given
    /// the table and its group. It is asked only for a table nearer than the
    /// best so far.
    func nearestTable(
        toCampus point: CGPoint,
        in scene: CatalogMapScene,
        where includes: (CatalogMapTable, Int) -> Bool
    ) -> (table: CatalogMapTable, localPoint: CGPoint)? {
        let locals = transforms.map { point.applying($0.inverted()) }
        let scales = transforms.map { TablePlacementFrame($0).metersPerMapPoint }
        var nearest: (table: CatalogMapTable, localPoint: CGPoint, distance: CGFloat)?
        for table in scene.tables {
            guard let group = groupByTable[table.id] else { continue }
            let rect = CGRect(origin: table.origin, size: scene.tableSize)
            let local = locals[group]
            let dx = max(rect.minX - local.x, 0, local.x - rect.maxX)
            let dy = max(rect.minY - local.y, 0, local.y - rect.maxY)
            let distance = hypot(dx, dy) * scales[group]
            if distance < nearest?.distance ?? .infinity, includes(table, group) {
                nearest = (table, local, distance)
            }
        }
        return nearest.map { ($0.table, $0.localPoint) }
    }

    private func isGroup(_ group: Int, on level: Int?) -> Bool {
        guard let level else { return true }
        return levelsByGroup[group].contains(level)
    }
}

/// How `BigSightCampusLayout` places venues and their tables.
enum VenuePlacementSource: Equatable, Sendable {
    /// The hand calibration of the official raster map, per event. The map
    /// of a Comiket without a bundled registration, and of every catalog
    /// while `VectorBaseMapSwitch` is off.
    case handCalibration
    /// The Comiket's registration (`TableRegistration`), for the vector map.
    /// Nothing here reads the hand calibration; with no registration no
    /// venue can be placed.
    case registration(TableRegistration?)

    /// The source for the map as `VectorBaseMapSwitch` sets it for this
    /// Comiket.
    static func current(eventNumber: Int) -> Self {
        VectorBaseMapSwitch.isEnabled(forComiket: eventNumber) ? .registration(.bundled(comiketNo: eventNumber)) : .handCalibration
    }
}

/// Maps catalog hall names (東123, 西12, 東1ホール, …) to the English-first
/// names the map badges use. The catalog codes stay in the Japanese
/// canonical address; everything an attendee reads in the UI goes through
/// these helpers so the hall selector, map badges, and addresses agree.
enum BigSightVenue {
    enum Direction: Sendable {
        case east
        case west
        case south

        var localizedName: String {
            switch self {
            case .east: String(localized: "East", comment: "Short hall direction in a space address, e.g. East あ02a")
            case .west: String(localized: "West", comment: "Short hall direction in a space address, e.g. West あ02a")
            case .south: String(localized: "South", comment: "Short hall direction in a space address, e.g. South あ02a")
            }
        }

        /// The letter that starts a catalog map name, as in `E2` or `W12`.
        var mapNameLetter: String {
            switch self {
            case .east: "E"
            case .west: "W"
            case .south: "S"
            }
        }
    }

    static func kind(matching value: String) -> BigSightVenuePlacement.Kind? {
        let name = normalized(value)
        if name.contains("東123") || name.contains("E123") || name.contains("EAST123") {
            return .east123
        }
        if name.contains("東456") || name.contains("E456") || name.contains("EAST456") {
            return .east456
        }
        if name.contains("東7") || name.contains("E7") || name.contains("EAST7") {
            return .east7
        }
        if name.contains("西") || name.contains("WEST") || name.contains("W12")
            || name.contains("W34")
        {
            return .west
        }
        if name.contains("南") || name.contains("SOUTH") || name.contains("S12")
            || name.contains("S34")
        {
            return .south
        }
        return nil
    }

    /// Whether a catalog area name is a wall area, such as 東１２３壁. Wall
    /// circles line the hall's outer walls and often have long lines.
    static func isWallArea(_ value: String) -> Bool {
        normalized(value).contains("壁")
    }

    static func direction(matching value: String) -> Direction? {
        let name = normalized(value)
        if name.contains("東") || name.hasPrefix("EAST") { return .east }
        if name.contains("西") || name.hasPrefix("WEST") { return .west }
        if name.contains("南") || name.hasPrefix("SOUTH") { return .south }
        return nil
    }

    /// The display name for a hall in the day's hall list, matching the
    /// venue badge on the map ("East 1–3", "West Halls").
    static func localizedHallName(for hall: UFDSchema.DayHall) -> String {
        if let kind = kind(matching: "\(hall.name) \(hall.mapName)") {
            return kind.displayName
        }
        return localizedHallName(forCatalogName: hall.name)
    }

    /// The display name for a hall or area name taken from a catalog address
    /// (東1, 西ホール, 東1–3ホール). Area names keep their number so the
    /// address stays as precise as the Japanese original.
    static func localizedHallName(forCatalogName value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "会場" {
            return String(localized: "Venue")
        }
        let withoutSuffix =
            trimmed.hasSuffix("ホール") ? String(trimmed.dropLast("ホール".count)) : trimmed
        return WhereAmIResolver.venueDisplayName(for: withoutSuffix)
    }

    private static func normalized(_ value: String) -> String {
        value
            .folding(options: [.widthInsensitive], locale: Locale(identifier: "ja_JP"))
            .uppercased()
            .replacingOccurrences(of: " ", with: "")
    }
}

struct BigSightCampusConnection: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let points: [CGPoint]
    let distanceMeters: Int

    init(id: String, name: String, points: [CGPoint]) {
        self.id = id
        self.name = name
        self.points = points
        distanceMeters = Int(
            zip(points, points.dropFirst()).reduce(0) { distance, pair in
                distance + hypot(pair.1.x - pair.0.x, pair.1.y - pair.0.y)
            }.rounded()
        )
    }
}

enum BigSightCampusLayout {
    /// A standard Comiket table is approximately 1.8 m wide and 40 catalog-map points wide.
    static let metersPerMapPoint: CGFloat = 1.8 / 40
    static let mapBoundaryPaddingMeters: CGFloat = 70
    static let additionalNorthBoundaryMeters: CGFloat = 100
    static let westHallGridAlignedCameraRotation = MapCameraMath.nearestQuarterTurnEquivalent(
        -degreesToRadians(westHallBaseRotationDegrees)
    )

    private static let westHallBaseRotationDegrees: CGFloat = 146.97977914964463

    /// Venue artwork alignment authored against OpenStreetMap for a specific event.
    /// `baseRotation` excludes the catalog's `mapRotation` so rotated map variants still
    /// compose correctly. Width and height remain independent because the alignment tool
    /// allows each edge to be fitted precisely to the basemap.
    private struct VenueCalibration {
        let coordinate: GeographicCoordinate
        let baseRotation: CGFloat
        let metersPerMapPoint: CGFloat
        let verticalMetersPerMapPoint: CGFloat

        init(
            coordinate: GeographicCoordinate,
            baseRotation: CGFloat,
            widthMeters: CGFloat,
            heightMeters: CGFloat,
            sceneSize: CGSize
        ) {
            self.coordinate = coordinate
            self.baseRotation = baseRotation
            metersPerMapPoint = widthMeters / sceneSize.width
            verticalMetersPerMapPoint = heightMeters / sceneSize.height
        }
    }

    // Representative building and orientation landmarks from OpenStreetMap and the official
    // Tokyo Big Sight floor diagrams. Artwork placement uses the calibrations below.
    static let eastBuilding = GeographicCoordinate(latitude: 35.6317268, longitude: 139.7977084)
    static let newEastBuilding = GeographicCoordinate(latitude: 35.6331039, longitude: 139.7991998)
    static let westBuilding = GeographicCoordinate(latitude: 35.6288139, longitude: 139.7950394)
    static let southBuilding = GeographicCoordinate(latitude: 35.6276546, longitude: 139.7949281)
    static let connectingBridge = GeographicCoordinate(latitude: 35.6311356, longitude: 139.7957938)
    static let entrancePlaza = GeographicCoordinate(latitude: 35.6297844, longitude: 139.7940718)
    static let northConcourse = GeographicCoordinate(latitude: 35.6305780, longitude: 139.7949472)
    static let westAtrium = GeographicCoordinate(latitude: 35.6289595, longitude: 139.7947228)
    static let linkSpace = GeographicCoordinate(latitude: 35.6327740, longitude: 139.7995499)

    /// The level-two Connecting Bridge from OpenStreetMap way 154080996. MapLibre sits
    /// below the opaque catalog artwork, so this boundary is repeated above that artwork
    /// using the source feature's exact geographic geometry.
    static let connectingBridgeFeature = BigSightOpenStreetMapFeature(
        id: 154_080_996,
        name: String(localized: "Connecting Bridge"),
        kind: .connectingBridge,
        coordinates: [
            GeographicCoordinate(latitude: 35.6312555, longitude: 139.7962873),
            GeographicCoordinate(latitude: 35.6312520, longitude: 139.7961186),
            GeographicCoordinate(latitude: 35.6312344, longitude: 139.7952893),
            GeographicCoordinate(latitude: 35.6310157, longitude: 139.7952349),
            GeographicCoordinate(latitude: 35.6310395, longitude: 139.7963414),
            GeographicCoordinate(latitude: 35.6311831, longitude: 139.7963526),
        ]
    )

    private static let origin = GeographicCoordinate(latitude: 35.6304, longitude: 139.7960)
    static func make(
        eventNumber: Int,
        day: Int,
        halls: [UFDSchema.DayHall],
        scenes: [Int: CatalogMapScene],
        placement: VenuePlacementSource = .handCalibration
    ) -> BigSightCampusScene? {
        let hallsByMapID = Dictionary(uniqueKeysWithValues: halls.map { ($0.externalMapId, $0) })
        let venues = scenes.values.compactMap { scene -> BigSightVenuePlacement? in
            guard let hall = hallsByMapID[scene.id.mapID],
                let kind = venueKind(hall: hall, scene: scene)
            else {
                return nil
            }
            if case .registration(let registration) = placement {
                guard let registration else { return nil }
                return registeredVenue(kind: kind, scene: scene, registration: registration)
            }

            let calibration = venueCalibration(
                eventNumber: eventNumber,
                kind: kind,
                sceneSize: scene.size
            )
            let anchor = venueAnchor(for: kind, calibration: calibration)
            return BigSightVenuePlacement(
                kind: kind,
                scene: scene,
                coordinate: anchor.coordinate,
                center: anchor.point,
                rotation: (calibration?.baseRotation ?? defaultRotation(for: kind))
                    + scene.layoutRotation,
                metersPerMapPoint: calibration?.metersPerMapPoint ?? metersPerMapPoint,
                verticalMetersPerMapPoint: calibration?.verticalMetersPerMapPoint
            )
        }
        .sorted { $0.scene.id.mapID < $1.scene.id.mapID }

        guard !venues.isEmpty else { return nil }

        let connections = makeConnections(venues: venues)
        let openStreetMapFeatures =
            [connectingBridgeFeature]
            + BigSightPedestrianWayCatalog.features
        let facilities = BigSightMapContextCatalog.facilities(
            eventNumber: eventNumber,
            venues: venues
        )
        var bounds = venues.dropFirst().reduce(venues[0].bounds) { $0.union($1.bounds) }
        for point in connections.flatMap(\.points) {
            bounds = bounds.union(CGRect(x: point.x, y: point.y, width: 1, height: 1))
        }
        for point in openStreetMapFeatures.flatMap(\.points) {
            bounds = bounds.union(CGRect(x: point.x, y: point.y, width: 1, height: 1))
        }
        for facility in facilities {
            bounds = bounds.union(
                CGRect(x: facility.center.x, y: facility.center.y, width: 1, height: 1))
        }
        bounds = bounds.insetBy(
            dx: -mapBoundaryPaddingMeters,
            dy: -mapBoundaryPaddingMeters
        )
        bounds.origin.y -= additionalNorthBoundaryMeters
        bounds.size.height += additionalNorthBoundaryMeters

        return BigSightCampusScene(
            id: .init(day: day, mapIDs: venues.map(\.id)),
            venues: venues,
            connections: connections,
            openStreetMapFeatures: openStreetMapFeatures,
            facilities: facilities,
            bounds: bounds
        )
    }

    /// A venue placed by the registration, or nil when it places none of the
    /// venue's tables.
    private static func registeredVenue(
        kind: BigSightVenuePlacement.Kind,
        scene: CatalogMapScene,
        registration: TableRegistration
    ) -> BigSightVenuePlacement? {
        let tables = RegisteredVenueTables(scene: scene, registration: registration)
        guard let transform = tables.mainTransform else { return nil }
        return BigSightVenuePlacement(kind: kind, scene: scene, transform: transform, registeredTables: tables)
    }

    private static let earthRadius = 6_378_137.0
    /// Campus metres per degree at the campus origin; `project` is linear in
    /// both.
    static let metersPerDegreeLongitude = .pi / 180 * earthRadius * cos(origin.latitude * .pi / 180)
    static let metersPerDegreeLatitude = .pi / 180 * earthRadius

    static func project(_ coordinate: GeographicCoordinate) -> CGPoint {
        let earthRadius = 6_378_137.0
        let latitudeRadians = origin.latitude * .pi / 180
        let x =
            (coordinate.longitude - origin.longitude) * .pi / 180
            * earthRadius * cos(latitudeRadians)
        let north = (coordinate.latitude - origin.latitude) * .pi / 180 * earthRadius
        return CGPoint(x: x, y: -north)
    }

    static func coordinate(from point: CGPoint) -> GeographicCoordinate {
        let earthRadius = 6_378_137.0
        let latitudeRadians = origin.latitude * .pi / 180
        return GeographicCoordinate(
            latitude: origin.latitude - Double(point.y) / earthRadius * 180 / .pi,
            longitude: origin.longitude
                + Double(point.x) / (earthRadius * cos(latitudeRadians)) * 180 / .pi
        )
    }

    private static func venueKind(
        hall: UFDSchema.DayHall,
        scene: CatalogMapScene
    ) -> BigSightVenuePlacement.Kind? {
        BigSightVenue.kind(matching: "\(hall.name) \(hall.mapName) \(scene.name)")
    }

    private static func venueAnchor(
        for kind: BigSightVenuePlacement.Kind,
        calibration: VenueCalibration?
    ) -> (coordinate: GeographicCoordinate, point: CGPoint) {
        if let calibration {
            return (calibration.coordinate, project(calibration.coordinate))
        }

        switch kind {
        case .east123, .east456, .east7, .west:
            preconditionFailure("Calibrated venue is missing alignment data")
        case .south:
            return (southBuilding, project(southBuilding))
        }
    }

    private static func venueCalibration(
        eventNumber: Int,
        kind: BigSightVenuePlacement.Kind,
        sceneSize: CGSize
    ) -> VenueCalibration? {
        // C109 draws its maps at C108's size. The C104 placement has no South
        // Halls, so a later Comiket uses it only for a hall C108 did not have.
        if eventNumber >= 108, let calibration = c108VenueCalibration(for: kind, sceneSize: sceneSize) {
            return calibration
        }
        return c104VenueCalibration(for: kind, sceneSize: sceneSize)
    }

    private static func c104VenueCalibration(
        for kind: BigSightVenuePlacement.Kind,
        sceneSize: CGSize
    ) -> VenueCalibration? {
        switch kind {
        case .east123:
            VenueCalibration(
                coordinate: GeographicCoordinate(
                    latitude: 35.631057820055005,
                    longitude: 139.79794721575166
                ),
                baseRotation: degreesToRadians(146.462),
                widthMeters: 275.8224542031329,
                heightMeters: 99.01318868830411,
                sceneSize: sceneSize
            )
        case .east456:
            VenueCalibration(
                coordinate: GeographicCoordinate(
                    latitude: 35.63237082511334,
                    longitude: 139.7975145453659
                ),
                baseRotation: degreesToRadians(-213.53800000000001),
                widthMeters: 271.05487926318995,
                heightMeters: 97.30175153037587,
                sceneSize: sceneSize
            )
        case .east7:
            VenueCalibration(
                coordinate: GeographicCoordinate(
                    latitude: 35.633471367816355,
                    longitude: 139.7994204284449
                ),
                baseRotation: degreesToRadians(-33.40707083299674),
                widthMeters: 113.01855361967942,
                heightMeters: 122.28236949014496,
                sceneSize: sceneSize
            )
        case .west:
            VenueCalibration(
                coordinate: GeographicCoordinate(
                    latitude: 35.62877144202331,
                    longitude: 139.79501092499783
                ),
                baseRotation: degreesToRadians(westHallBaseRotationDegrees),
                widthMeters: 205.27930023717607,
                heightMeters: 145.97639127976964,
                sceneSize: sceneSize
            )
        case .south:
            nil
        }
    }

    private static func c108VenueCalibration(
        for kind: BigSightVenuePlacement.Kind,
        sceneSize: CGSize
    ) -> VenueCalibration? {
        switch kind {
        case .east123:
            VenueCalibration(
                coordinate: GeographicCoordinate(
                    latitude: 35.631057820055005,
                    longitude: 139.79794721575166
                ),
                baseRotation: degreesToRadians(146.462),
                widthMeters: 275.8224542031329,
                heightMeters: 103.72809983536543,
                sceneSize: sceneSize
            )
        case .east7:
            VenueCalibration(
                coordinate: GeographicCoordinate(
                    latitude: 35.633471367816355,
                    longitude: 139.7994204284449
                ),
                baseRotation: degreesToRadians(-33.40707083299674),
                widthMeters: 113.01855361967942,
                heightMeters: 122.28236949014496,
                sceneSize: sceneSize
            )
        case .west:
            VenueCalibration(
                coordinate: GeographicCoordinate(
                    latitude: 35.62877144202331,
                    longitude: 139.79501092499783
                ),
                baseRotation: degreesToRadians(westHallBaseRotationDegrees),
                widthMeters: 205.27930023717607,
                heightMeters: 152.81943451220806,
                sceneSize: sceneSize
            )
        case .south:
            VenueCalibration(
                coordinate: GeographicCoordinate(
                    latitude: 35.62700699450169,
                    longitude: 139.7956005438195
                ),
                baseRotation: degreesToRadians(56.39305764784899),
                widthMeters: 164.32035141970715,
                heightMeters: 90.11116045596845,
                sceneSize: sceneSize
            )
        case .east456:
            nil
        }
    }

    private static func degreesToRadians(_ degrees: CGFloat) -> CGFloat {
        degrees * .pi / 180
    }

    private static func defaultRotation(for kind: BigSightVenuePlacement.Kind) -> CGFloat {
        switch kind {
        case .east123, .east456, .east7, .west:
            preconditionFailure("Calibrated venue is missing alignment data")
        case .south: CGFloat(50.8873 * .pi / 180)
        }
    }

    private static func makeConnections(
        venues: [BigSightVenuePlacement]
    ) -> [BigSightCampusConnection] {
        let venueByKind = Dictionary(grouping: venues, by: \.kind).mapValues { $0[0] }
        let eastMain = venueByKind[.east123] ?? venueByKind[.east456]
        let eastCenter = project(eastBuilding)
        let link = project(linkSpace)
        let bridge = project(connectingBridge)
        let north = project(northConcourse)
        let entrance = project(entrancePlaza)
        let atrium = project(westAtrium)
        var result: [BigSightCampusConnection] = []

        if venueByKind[.east123] != nil, venueByKind[.east456] != nil {
            result.append(
                BigSightCampusConnection(
                    id: "east-galleria",
                    name: String(localized: "Galleria"),
                    points: [
                        venueByKind[.east123]!.center, eastCenter, venueByKind[.east456]!.center,
                    ]
                ))
        }

        if let east7 = venueByKind[.east7], eastMain != nil {
            result.append(
                BigSightCampusConnection(
                    id: "east-link-space",
                    name: String(localized: "Link Space"),
                    points: [east7.center, link, eastCenter]
                ))
        }

        if eastMain != nil, venueByKind[.west] != nil || venueByKind[.south] != nil {
            result.append(
                BigSightCampusConnection(
                    id: "east-entrance-concourse",
                    name: String(localized: "North Concourse"),
                    points: [eastCenter, bridge, north, entrance]
                ))
        }

        if let west = venueByKind[.west] {
            result.append(
                BigSightCampusConnection(
                    id: "entrance-west-atrium",
                    name: String(localized: "West Atrium"),
                    points: [entrance, atrium, west.center]
                ))
        }

        if let south = venueByKind[.south] {
            let southConcourse = CGPoint(
                x: entrance.x * 0.45 + south.center.x * 0.55,
                y: entrance.y * 0.45 + south.center.y * 0.55
            )
            result.append(
                BigSightCampusConnection(
                    id: "entrance-south-concourse",
                    name: String(localized: "South Concourse"),
                    points: [entrance, southConcourse, south.center]
                ))
        }

        return result
    }
}
