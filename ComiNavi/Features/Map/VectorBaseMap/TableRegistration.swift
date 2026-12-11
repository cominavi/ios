import CoreGraphics
import Foundation
import OSLog

/// The registration of one Comiket (`registration-c<N>.json`,
/// `docs/design/map-vector.md`, "Registration: placing tables"): for each
/// catalog hall, the affine transform from the catalog's high-resolution map
/// units (`ComiketLayoutWC.xpos2`/`ypos2`) to longitude and latitude.
///
/// With `VectorBaseMapSwitch` on, every table is placed through it, and
/// nothing reads the hand calibration in `BigSightCampusLayout`. The
/// reference implementation is `table_transform` in
/// `Tools/MapPreview/mapdata.py` (and `tableTransform` in its page); the tests
/// compare the two on sample tables.
struct TableRegistration: Equatable, Sendable {
    /// `[a, b, c, d, e, f]`: `lng = a·x + b·y + c`, `lat = d·x + e·y + f`.
    struct Transform: Equatable, Hashable, Sendable {
        let a, b, c, d, e, f: Double

        init(_ values: [Double]) throws {
            guard values.count == 6, values.allSatisfy(\.isFinite) else {
                throw LoadError.malformed("transform must hold six finite numbers")
            }
            (a, b, c, d, e, f) = (values[0], values[1], values[2], values[3], values[4], values[5])
        }

        /// Longitude and latitude of a point in map units.
        func apply(x: Double, y: Double) -> (longitude: Double, latitude: Double) {
            (a * x + b * y + c, d * x + e * y + f)
        }

        /// The same transform into the scene's campus coordinates (metres,
        /// y pointing south; `BigSightCampusLayout.project`). The projection is
        /// linear in longitude and latitude, so the result is affine too.
        var campusTransform: CGAffineTransform {
            let origin = BigSightCampusLayout.project(GeographicCoordinate(latitude: f, longitude: c))
            let metersPerLongitude = BigSightCampusLayout.metersPerDegreeLongitude
            let metersPerLatitude = BigSightCampusLayout.metersPerDegreeLatitude
            return CGAffineTransform(
                a: a * metersPerLongitude,
                b: -d * metersPerLatitude,
                c: b * metersPerLongitude,
                d: -e * metersPerLatitude,
                tx: origin.x,
                ty: origin.y
            )
        }
    }

    struct Region: Equatable, Sendable {
        let blocks: [String]
        /// `[first, last]`, inclusive, or nil for every space of the blocks.
        let spaces: ClosedRange<Int>?
        let transform: Transform

        func holds(blockName: String, spaceNumber: Int) -> Bool {
            blocks.contains(blockName) && (spaces?.contains(spaceNumber) ?? true)
        }
    }

    struct Hall: Equatable, Sendable {
        /// `ComiketAreaWC.name`, for example `東１`.
        let area: String
        /// `ComiketAreaWC.id`; tables belong to it by `ComiketLayoutWC.hallId`.
        let areaID: Int
        let mapID: Int
        /// The base map `id` of the hall, for example `hall.e1`.
        let baseMapHallID: String
        let transform: Transform
        let regions: [Region]

        /// The first region that lists the table's block (and space);
        /// otherwise the hall's own transform.
        func transform(blockName: String, spaceNumber: Int) -> Transform {
            regions.first { $0.holds(blockName: blockName, spaceNumber: spaceNumber) }?.transform ?? transform
        }
    }

    enum LoadError: Error, Equatable {
        case malformed(String)
    }

    static let resourceSubdirectory = "MapData/BigSight"

    let comiketNo: Int
    let halls: [Hall]
    /// The base map `id`s of the movable partitions that this Comiket opens
    /// (`partition.e1-e2`). The map draws every other partition as a wall.
    var openPartitions: Set<String> = []

    func hall(areaID: Int) -> Hall? {
        halls.first { $0.areaID == areaID }
    }

    /// The registered hall of a table: by `hallId`, else (tables built
    /// without one) by the area name on the table's map.
    func hall(for table: CatalogMapTable, mapID: Int) -> Hall? {
        if let hallID = table.hallID {
            return hall(areaID: hallID)
        }
        guard let name = table.hallName else { return nil }
        return halls.first { $0.mapID == mapID && $0.area == name }
    }

    func transform(for table: CatalogMapTable, mapID: Int) -> Transform? {
        hall(for: table, mapID: mapID)?.transform(
            blockName: table.blockName,
            spaceNumber: table.id.spaceNumber
        )
    }

    // MARK: Loading

    static func load(from data: Data) throws -> TableRegistration {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            object["schema"] as? String == "cominavi.registration",
            object["schemaVersion"] as? Int == 1,
            let comiketNo = object["comiketNo"] as? Int,
            let halls = object["halls"] as? [[String: Any]]
        else { throw LoadError.malformed("not a cominavi.registration version 1 file") }
        return TableRegistration(
            comiketNo: comiketNo,
            halls: try halls.map { hall in
                guard let area = hall["area"] as? String,
                    let areaID = hall["areaId"] as? Int,
                    let mapID = hall["mapId"] as? Int,
                    let baseMapHallID = hall["hall"] as? String,
                    let transform = hall["transform"] as? [Double]
                else { throw LoadError.malformed("hall without area, areaId, mapId, hall or transform") }
                return Hall(
                    area: area,
                    areaID: areaID,
                    mapID: mapID,
                    baseMapHallID: baseMapHallID,
                    transform: try Transform(transform),
                    regions: try ((hall["regions"] as? [[String: Any]]) ?? []).map { region in
                        guard let blocks = region["blocks"] as? [String],
                            let transform = region["transform"] as? [Double]
                        else { throw LoadError.malformed("region of \(area) without blocks or transform") }
                        var spaces: ClosedRange<Int>?
                        if let pair = region["spaces"] as? [Int] {
                            guard pair.count == 2, pair[0] <= pair[1] else {
                                throw LoadError.malformed("region of \(area) with bad spaces")
                            }
                            spaces = pair[0]...pair[1]
                        }
                        return Region(blocks: blocks, spaces: spaces, transform: try Transform(transform))
                    }
                )
            },
            openPartitions: Set(
                try ((object["openPartitions"] as? [[String: Any]]) ?? []).map { entry in
                    guard let partition = entry["partition"] as? String
                    else { throw LoadError.malformed("open partition without partition") }
                    return partition
                })
        )
    }

    private static let cache = BundledRegistrationCache()

    /// The bundled `registration-c<comiketNo>.json`, or nil when the app has
    /// none for that Comiket. Read once per Comiket.
    static func bundled(comiketNo: Int, bundle: Bundle = .main) -> TableRegistration? {
        cache.registration(comiketNo: comiketNo, bundle: bundle)
    }

    static func loadBundled(comiketNo: Int, bundle: Bundle) -> TableRegistration? {
        guard let url = BundledMapResource.url(
            named: "registration-c\(comiketNo)",
            extension: "json",
            subdirectory: resourceSubdirectory,
            bundle: bundle
        ) else { return nil }
        do {
            return try load(from: Data(contentsOf: url))
        } catch {
            Logger(subsystem: Bundle.main.bundleIdentifier ?? "ComiNavi", category: "VectorVenueMap").error(
                "Unable to read the C\(comiketNo) registration: \(String(describing: error), privacy: .public)"
            )
            return nil
        }
    }
}

private final class BundledRegistrationCache: @unchecked Sendable {
    private let lock = NSLock()
    private var registrations: [Int: TableRegistration?] = [:]

    func registration(comiketNo: Int, bundle: Bundle) -> TableRegistration? {
        lock.lock()
        defer { lock.unlock() }
        if let cached = registrations[comiketNo] { return cached }
        let registration = TableRegistration.loadBundled(comiketNo: comiketNo, bundle: bundle)
        registrations[comiketNo] = registration
        return registration
    }
}
