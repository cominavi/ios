import CoreGraphics
import Foundation

/// The run-time sources of the vector venue (`docs/design/map-vector.md`,
/// "Style"): `venue-tables`, `venue-space-numbers` and `venue-block-labels`,
/// made from the catalog's tables placed through the registration.
///
/// - `venue-tables`: one polygon per table (`kind: table`) and the line
///   between its two spaces (`kind: divider`), on the levels of its hall.
/// - `venue-space-numbers`: a point in the middle of each table with its space
///   number ("07").
/// - `venue-block-labels`: block letters (`kind: block`) beside each run of a
///   block's tables, the hall code (`kind: hallCode`, "E1") in the hall's
///   largest free spot, and the name of each hall without tables
///   (`kind: hallName`). Every point has the `label` it draws.
///
/// Labels never overlap tables. A label's `size` is its em in metres: the
/// style scales it with the zoom like the map itself (`VenueLabelSize`), so
/// a label that fits between the tables at one zoom fits at every zoom. A
/// label upright on screen turns with the camera over the map, so each label
/// keeps a circle of `clearance(em:)` free: the label fits in it at every
/// rotation.
enum VenueTableFeatures {
    struct Output: Equatable, @unchecked Sendable {
        let tables: [String: Any]
        let numbers: [String: Any]
        let labels: [String: Any]

        static func == (lhs: Output, rhs: Output) -> Bool {
            NSDictionary(dictionary: lhs.tables).isEqual(to: rhs.tables)
                && NSDictionary(dictionary: lhs.numbers).isEqual(to: rhs.numbers)
                && NSDictionary(dictionary: lhs.labels).isEqual(to: rhs.labels)
        }
    }

    /// A placed label, in campus metres.
    struct LabelPlacement: Equatable {
        enum Kind: String {
            case block
            case hallCode
        }

        let kind: Kind
        let text: String
        let center: CGPoint
        /// The em in metres.
        let em: CGFloat
        let levels: [Int]
    }

    /// Block letters: the largest em they take, and the smallest a letter
    /// may shrink to before its run goes without one.
    static let blockMaximumEm: CGFloat = 3.0
    static let blockMinimumEm: CGFloat = 1.2
    static let emStep: CGFloat = 0.1
    /// The gap between a run of tables and its letter's free circle.
    static let blockGap: CGFloat = 0.25
    /// The hall code ("E1"): its largest em. It is drawn from the zoom at
    /// which the whole hall fills a phone, so it takes all the room it has.
    static let hallCodeMaximumEm: CGFloat = 10
    /// Below this em inside the hall, the code goes outside it.
    static let hallCodeOutsideEm: CGFloat = 7
    /// How far outside its hall a code may go.
    static let hallCodeOutsideReach: CGFloat = 40
    static let hallCodeMinimumEm: CGFloat = 1.5
    static let freeSpotGridStep: CGFloat = 1

    /// The radius of the circle that holds a label of `characters` at any
    /// rotation, for an em in metres. A kana is about one em square; Latin
    /// letters and digits are narrower. The halo adds a little.
    static func clearance(em: CGFloat, characters: Int) -> CGFloat {
        let width = characters <= 1 ? 0.92 * em : 0.62 * em * CGFloat(characters)
        let height = 0.92 * em
        return hypot(width, height) / 2 + 0.06 * em
    }

    // MARK: Building

    static func make(
        venues: [BigSightVenuePlacement],
        baseMap: [String: Any],
        language: String
    ) -> Output {
        let halls = BaseMapHalls(baseMap, language: language)
        var tableFeatures: [[String: Any]] = []
        var numberFeatures: [[String: Any]] = []
        var labels: [LabelPlacement] = []
        var hallsWithTables: Set<String> = []
        // Hall codes of every venue: one placed outside its hall may lie
        // near another venue's.
        var outsidePlaced: [LabelCircle] = []

        for venue in venues {
            guard let registered = venue.registeredTables else { continue }
            let scene = venue.scene
            let index = VenueTableIndex(venue: venue)
            for table in scene.tables {
                guard let group = registered.groupByTable[table.id] else { continue }
                let hallID = registered.baseMapHallIDs[group]
                hallsWithTables.insert(hallID)
                let levels = halls.levels[hallID] ?? [VenueStyleFilter.defaultLevel]
                tableFeatures.append(
                    tableFeature(
                        table,
                        size: scene.tableSize,
                        transform: registered.registrationTransforms[group],
                        levels: levels
                    ))
                tableFeatures.append(
                    dividerFeature(
                        table,
                        size: scene.tableSize,
                        transform: registered.registrationTransforms[group],
                        levels: levels
                    ))
            }

            numberFeatures += numbers(venue: venue, halls: halls)

            // Hall codes first: they need the most room. In the hall's
            // largest free spot; when that is too small to read with the
            // whole hall on screen, just outside the hall instead.
            var placed: [LabelCircle] = []
            for hallID in Array(Set(registered.baseMapHallIDs)).sorted() {
                guard let ring = halls.rings[hallID], let code = halls.codes[hallID] else { continue }
                let characters = code.count
                var spot = freeSpot(in: ring, preferring: halls.labelPoints[hallID], index: index)
                if (spot?.clearance ?? 0) < clearance(em: hallCodeOutsideEm, characters: characters),
                    let outside = outsideSpot(
                        of: ring,
                        halls: halls,
                        index: index,
                        placed: outsidePlaced,
                        target: clearance(em: hallCodeMaximumEm, characters: characters)
                    ),
                    outside.clearance > spot?.clearance ?? 0
                {
                    spot = outside
                }
                guard let spot else { continue }
                var em = hallCodeMaximumEm
                while em >= hallCodeMinimumEm, clearance(em: em, characters: characters) > spot.clearance {
                    em -= emStep
                }
                guard em >= hallCodeMinimumEm else { continue }
                let circle = LabelCircle(center: spot.center, radius: clearance(em: em, characters: characters))
                placed.append(circle)
                outsidePlaced.append(circle)
                labels.append(
                    LabelPlacement(
                        kind: .hallCode,
                        text: code,
                        center: spot.center,
                        em: em,
                        levels: halls.levels[hallID] ?? [VenueStyleFilter.defaultLevel]
                    ))
            }

            labels += blockLabels(venue: venue, halls: halls, index: index, placed: &placed)
        }

        var labelFeatures = labels.map { label -> [String: Any] in
            pointFeature(
                at: label.center,
                properties: [
                    "kind": label.kind.rawValue,
                    "label": label.text,
                    "size": Double(label.em),
                    "levels": label.levels,
                ])
        }
        // Halls without tables keep their name at every zoom.
        for hallID in halls.labelPoints.keys.sorted() where !hallsWithTables.contains(hallID) {
            guard let point = halls.labelPoints[hallID], let name = halls.names[hallID] else { continue }
            labelFeatures.append(
                pointFeature(
                    at: point,
                    properties: [
                        "kind": "hallName",
                        "label": name,
                        "levels": halls.levels[hallID] ?? [VenueStyleFilter.defaultLevel],
                    ]))
        }
        return Output(
            tables: collection(tableFeatures), numbers: collection(numberFeatures), labels: collection(labelFeatures))
    }

    /// The text of a block letter: catalog names use full-width Latin letters
    /// (`Ａ`), drawn as ASCII so the bundled Latin glyphs cover them. Kana
    /// stay as they are.
    static func displayName(forBlock name: String) -> String {
        String(
            String.UnicodeScalarView(
                name.unicodeScalars.map { scalar in
                    (0xFF01...0xFF5E).contains(scalar.value)
                        ? Unicode.Scalar(scalar.value - 0xFEE0) ?? scalar : scalar
                }))
    }

    // MARK: Space numbers

    /// The space number of each table as the official map prints it, with two
    /// digits ("07"). Its em is the largest that keeps it inside its table at
    /// every rotation of the map.
    private static func numbers(venue: BigSightVenuePlacement, halls: BaseMapHalls) -> [[String: Any]] {
        guard let registered = venue.registeredTables else { return [] }
        let size = venue.scene.tableSize
        return venue.scene.tables.compactMap { table in
            guard let group = registered.groupByTable[table.id] else { return nil }
            let transform = registered.transforms[group]
            let rect = CGRect(origin: table.origin, size: size)
            let center = CGPoint(x: rect.midX, y: rect.midY).applying(transform)
            let ring = [
                CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY),
            ].map { $0.applying(transform) }
            let text = String(format: "%02d", table.id.spaceNumber)
            // The clearance grows in proportion to the em.
            let em = PlanarGeometry.distance(from: center, toRing: ring) / clearance(em: 1, characters: text.count)
            return pointFeature(
                at: center,
                properties: [
                    "label": text,
                    "size": (Double(em) * 100).rounded(.down) / 100,
                    "levels": halls.levels[registered.baseMapHallIDs[group]] ?? [VenueStyleFilter.defaultLevel],
                ])
        }
    }

    // MARK: Block letters

    /// A connected run of one block's tables, as in `blockLabelFeatures` of
    /// the preview tool: tables within 1.6 table sizes of each other.
    static func runs(of tables: [CatalogMapTable], tableSize: CGSize) -> [[CatalogMapTable]] {
        let reach = 1.6 * max(tableSize.width, tableSize.height)
        var result: [[CatalogMapTable]] = []
        let byBlock = Dictionary(grouping: tables, by: \.id.blockID)
        for blockID in byBlock.keys.sorted() {
            let block = byBlock[blockID] ?? []
            var parent = Array(block.indices)
            func root(_ index: Int) -> Int {
                var index = index
                while parent[index] != index {
                    parent[index] = parent[parent[index]]
                    index = parent[index]
                }
                return index
            }
            for i in block.indices {
                for j in block.indices where j > i {
                    if abs(block[i].origin.x - block[j].origin.x) <= reach,
                        abs(block[i].origin.y - block[j].origin.y) <= reach
                    {
                        parent[root(i)] = root(j)
                    }
                }
            }
            var groups: [Int: [CatalogMapTable]] = [:]
            var order: [Int] = []
            for index in block.indices {
                let key = root(index)
                if groups[key] == nil { order.append(key) }
                groups[key, default: []].append(block[index])
            }
            result += order.compactMap { groups[$0] }
        }
        return result
    }

    private struct Candidate {
        let center: (CGFloat) -> CGPoint
    }

    private static func blockLabels(
        venue: BigSightVenuePlacement,
        halls: BaseMapHalls,
        index: VenueTableIndex,
        placed: inout [LabelCircle]
    ) -> [LabelPlacement] {
        guard let registered = venue.registeredTables else { return [] }
        let scene = venue.scene
        let placedTables = scene.tables.filter { registered.groupByTable[$0.id] != nil }

        struct Run {
            let text: String
            let hallID: String
            /// The outlines its letter may stand in: its hall's, and those
            /// of the halls on the same floor that its tables reach into
            /// across an open partition (C109's ハ and ス).
            let rooms: [[CGPoint]]
            let candidates: [Candidate]
            var bestFit: CGFloat
        }
        var runs: [Run] = []
        for run in Self.runs(of: placedTables, tableSize: scene.tableSize) {
            // The run's middle table gives the transform: a run sits inside
            // one hall, and a region's edge never splits a run in two halls.
            let middle = run[run.count / 2]
            guard let group = registered.groupByTable[middle.id] else { continue }
            let transform = registered.transforms[group]
            let minX = run.map(\.origin.x).min() ?? 0
            let maxX = (run.map(\.origin.x).max() ?? 0) + scene.tableSize.width
            let minY = run.map(\.origin.y).min() ?? 0
            let maxY = (run.map(\.origin.y).max() ?? 0) + scene.tableSize.height
            let midX = (minX + maxX) / 2
            let midY = (minY + maxY) / 2
            let ends: [(CGPoint, CGVector)] = [
                (CGPoint(x: minX, y: midY), CGVector(dx: -1, dy: 0)),
                (CGPoint(x: maxX, y: midY), CGVector(dx: 1, dy: 0)),
            ]
            let sides: [(CGPoint, CGVector)] = [
                (CGPoint(x: midX, y: minY), CGVector(dx: 0, dy: -1)),
                (CGPoint(x: midX, y: maxY), CGVector(dx: 0, dy: 1)),
            ]
            // Beside the run a quarter from each end, for a run whose ends
            // and middle have no room.
            let horizontal = maxX - minX >= maxY - minY
            let quarters: [(CGPoint, CGVector)] = horizontal
                ? [0.25, 0.75].flatMap { t -> [(CGPoint, CGVector)] in
                    let x = minX + (maxX - minX) * t
                    return [(CGPoint(x: x, y: minY), CGVector(dx: 0, dy: -1)), (CGPoint(x: x, y: maxY), CGVector(dx: 0, dy: 1))]
                }
                : [0.25, 0.75].flatMap { t -> [(CGPoint, CGVector)] in
                    let y = minY + (maxY - minY) * t
                    return [(CGPoint(x: minX, y: y), CGVector(dx: -1, dy: 0)), (CGPoint(x: maxX, y: y), CGVector(dx: 1, dy: 0))]
                }
            // Letters go at the ends of a run along its long side, as on the
            // official maps; beside it only when no end has room.
            let along = (horizontal ? ends + sides : sides + ends) + quarters
            let text = displayName(forBlock: middle.blockName)
            let characters = text.count
            let candidates = along.map { start, direction -> Candidate in
                let origin = start.applying(transform)
                let ahead = CGPoint(x: start.x + direction.dx, y: start.y + direction.dy).applying(transform)
                let length = max(hypot(ahead.x - origin.x, ahead.y - origin.y), .ulpOfOne)
                let unit = CGVector(dx: (ahead.x - origin.x) / length, dy: (ahead.y - origin.y) / length)
                return Candidate { em in
                    let distance = clearance(em: em, characters: characters) + blockGap
                    return CGPoint(x: origin.x + unit.dx * distance, y: origin.y + unit.dy * distance)
                }
            }
            let hallID = registered.baseMapHallIDs[group]
            let levels = Set(halls.levels[hallID] ?? [])
            let beside = halls.rings.filter { id, ring in
                id != hallID && !levels.isDisjoint(with: halls.levels[id] ?? [])
                    && run.contains { venue.reaches($0, into: ring) }
            }
            let rooms = (halls.rings[hallID].map { [$0] } ?? []) + beside.values
            var fit: CGFloat = 0
            var em = blockMaximumEm
            while em >= blockMinimumEm - 0.001, fit == 0 {
                let radius = clearance(em: em, characters: characters)
                if candidates.contains(where: {
                    isFree(LabelCircle(center: $0.center(em), radius: radius), rooms: rooms, index: index, placed: [])
                }) {
                    fit = em
                }
                em -= emStep
            }
            guard fit > 0 else { continue }
            runs.append(Run(text: text, hallID: hallID, rooms: rooms, candidates: candidates, bestFit: fit))
        }
        guard !runs.isEmpty else { return [] }

        // One size for most letters of a venue: the median fit. A run with
        // less room keeps a smaller letter only when its block has no other.
        let fits = runs.map(\.bestFit).sorted()
        let uniform = fits[fits.count / 2]
        let blocksWithRoom = Set(runs.filter { $0.bestFit >= uniform * 0.6 }.map(\.text))
        var result: [LabelPlacement] = []
        let order = runs.indices.sorted { runs[$0].bestFit > runs[$1].bestFit }
        for runIndex in order {
            let run = runs[runIndex]
            if run.bestFit < uniform * 0.6, blocksWithRoom.contains(run.text) { continue }
            var em = min(run.bestFit, uniform)
            let characters = run.text.count
            var chosen: (CGPoint, CGFloat)?
            while chosen == nil, em >= blockMinimumEm - 0.001 {
                let radius = clearance(em: em, characters: characters)
                for candidate in run.candidates {
                    let circle = LabelCircle(center: candidate.center(em), radius: radius)
                    if isFree(circle, rooms: run.rooms, index: index, placed: placed) {
                        chosen = (circle.center, em)
                        placed.append(circle)
                        break
                    }
                }
                em -= emStep
            }
            guard let (center, chosenEm) = chosen else { continue }
            result.append(
                LabelPlacement(
                    kind: .block,
                    text: run.text,
                    center: center,
                    em: (chosenEm * 10).rounded() / 10,
                    levels: halls.levels[run.hallID] ?? [VenueStyleFilter.defaultLevel]
                ))
        }
        return result
    }

    /// Whether the circle lies in one room, or in several together: it may
    /// cross the line that two of them share, but no outer wall of theirs.
    /// The base map gives a shared line as one edge with the same two corners
    /// in both outlines; any other edge counts as a wall.
    static func isInside(_ circle: LabelCircle, rooms: [[CGPoint]]) -> Bool {
        guard rooms.contains(where: { PlanarGeometry.contains($0, circle.center) }) else { return false }
        for (number, ring) in rooms.enumerated() {
            for index in ring.indices {
                let a = ring[index]
                let b = ring[(index + 1) % ring.count]
                guard PlanarGeometry.distance(from: circle.center, toSegment: a, b) < circle.radius else { continue }
                let isShared = rooms.enumerated().contains { other, room in
                    other != number && PlanarGeometry.hasEdge(room, a, b)
                }
                if !isShared { return false }
            }
        }
        return true
    }

    private static func isFree(
        _ circle: LabelCircle,
        rooms: [[CGPoint]],
        index: VenueTableIndex,
        placed: [LabelCircle]
    ) -> Bool {
        guard rooms.isEmpty || isInside(circle, rooms: rooms) else { return false }
        guard index.distance(from: circle.center, within: circle.radius) >= circle.radius else { return false }
        return !placed.contains { hypot($0.center.x - circle.center.x, $0.center.y - circle.center.y) < $0.radius + circle.radius }
    }

    /// The point of a hall farthest from every table and wall, on a grid;
    /// among points within 10 % of the best, the one nearest `preferring`.
    static func freeSpot(
        in ring: [CGPoint],
        preferring: CGPoint?,
        index: VenueTableIndex
    ) -> (center: CGPoint, clearance: CGFloat)? {
        let xs = ring.map(\.x)
        let ys = ring.map(\.y)
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return nil }
        let limit = 8 as CGFloat
        var spots: [(CGPoint, CGFloat)] = []
        var y = minY + freeSpotGridStep / 2
        while y < maxY {
            var x = minX + freeSpotGridStep / 2
            while x < maxX {
                let point = CGPoint(x: x, y: y)
                if PlanarGeometry.contains(ring, point) {
                    let clearance = min(
                        PlanarGeometry.distance(from: point, toRing: ring),
                        index.distance(from: point, within: limit)
                    )
                    spots.append((point, clearance))
                }
                x += freeSpotGridStep
            }
            y += freeSpotGridStep
        }
        guard let best = spots.map(\.1).max(), best > 0 else { return nil }
        let target = preferring ?? CGPoint(x: (minX + maxX) / 2, y: (minY + maxY) / 2)
        return spots
            .filter { $0.1 >= best * 0.9 }
            .min { hypot($0.0.x - target.x, $0.0.y - target.y) < hypot($1.0.x - target.x, $1.0.y - target.y) }
            .map { ($0.0, $0.1) }
    }

    /// A point outside the hall, off every hall and table, with a clear
    /// circle of `target` (or the largest there is), as near the hall as
    /// possible; on a 2 m grid within `hallCodeOutsideReach`.
    static func outsideSpot(
        of ring: [CGPoint],
        halls: BaseMapHalls,
        index: VenueTableIndex,
        placed: [LabelCircle],
        target: CGFloat
    ) -> (center: CGPoint, clearance: CGFloat)? {
        let xs = ring.map(\.x)
        let ys = ring.map(\.y)
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return nil }
        let reach = hallCodeOutsideReach
        let area = CGRect(x: minX - reach, y: minY - reach, width: maxX - minX + 2 * reach, height: maxY - minY + 2 * reach)
        // Every hall whose bounds meet the area, even one that crosses it
        // with no corner inside.
        let reachable = area.insetBy(dx: -target, dy: -target)
        let nearbyRings = halls.rings.values.filter { other in
            var bounds = CGRect.null
            for point in other { bounds = bounds.union(CGRect(origin: point, size: .zero)) }
            return bounds.intersects(reachable)
        }
        let step: CGFloat = 2
        var best: (center: CGPoint, clearance: CGFloat, distance: CGFloat)?
        var y = area.minY
        while y <= area.maxY {
            var x = area.minX
            while x <= area.maxX {
                let point = CGPoint(x: x, y: y)
                x += step
                guard !nearbyRings.contains(where: { PlanarGeometry.contains($0, point) }) else { continue }
                let distance = PlanarGeometry.distance(from: point, toRing: ring)
                guard distance <= reach else { continue }
                var clear = min(target, index.distance(from: point, within: target))
                for other in nearbyRings where clear > 0 {
                    clear = min(clear, PlanarGeometry.distance(from: point, toRing: other))
                }
                for circle in placed where clear > 0 {
                    clear = min(clear, hypot(circle.center.x - point.x, circle.center.y - point.y) - circle.radius)
                }
                guard clear > 0 else { continue }
                if let current = best,
                    clear < current.clearance || (clear == current.clearance && distance >= current.distance)
                {
                    continue
                }
                best = (point, clear, distance)
            }
            y += step
        }
        return best.map { ($0.center, $0.clearance) }
    }

    // MARK: GeoJSON

    private static func coordinate(_ point: CGPoint) -> [Double] {
        let coordinate = BigSightCampusLayout.coordinate(from: point)
        return [coordinate.longitude, coordinate.latitude]
    }

    private static func pointFeature(at point: CGPoint, properties: [String: Any]) -> [String: Any] {
        [
            "type": "Feature",
            "geometry": ["type": "Point", "coordinates": coordinate(point)],
            "properties": properties,
        ]
    }

    /// The table's ring in longitude and latitude, straight from the
    /// registration (the preview tool's `tableFeatures`).
    static func tableRing(
        _ table: CatalogMapTable,
        size: CGSize,
        transform: TableRegistration.Transform
    ) -> [[Double]] {
        let x = Double(table.origin.x)
        let y = Double(table.origin.y)
        let w = Double(size.width)
        let h = Double(size.height)
        return [(x, y), (x, y + h), (x + w, y + h), (x + w, y), (x, y)].map { point in
            let placed = transform.apply(x: point.0, y: point.1)
            return [placed.longitude, placed.latitude]
        }
    }

    private static func tableFeature(
        _ table: CatalogMapTable,
        size: CGSize,
        transform: TableRegistration.Transform,
        levels: [Int]
    ) -> [String: Any] {
        [
            "type": "Feature",
            "geometry": ["type": "Polygon", "coordinates": [tableRing(table, size: size, transform: transform)]],
            "properties": [
                "kind": "table",
                "levels": levels,
                "block": table.blockName,
                "space": table.id.spaceNumber,
            ],
        ]
    }

    private static func dividerFeature(
        _ table: CatalogMapTable,
        size: CGSize,
        transform: TableRegistration.Transform,
        levels: [Int]
    ) -> [String: Any] {
        let x = Double(table.origin.x)
        let y = Double(table.origin.y)
        let w = Double(size.width)
        let h = Double(size.height)
        let ends: [(Double, Double)] =
            switch table.orientation {
            case .aLeft, .aRight: [(x + w / 2, y), (x + w / 2, y + h)]
            case .aTop, .aBottom: [(x, y + h / 2), (x + w, y + h / 2)]
            }
        return [
            "type": "Feature",
            "geometry": [
                "type": "LineString",
                "coordinates": ends.map { point in
                    let placed = transform.apply(x: point.0, y: point.1)
                    return [placed.longitude, placed.latitude]
                },
            ],
            "properties": ["kind": "divider", "levels": levels],
        ]
    }

    private static func collection(_ features: [[String: Any]]) -> [String: Any] {
        ["type": "FeatureCollection", "features": features]
    }

    static func data(_ collection: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: LocalCJKBaseline.prepared(collection))) ?? Data(#"{"type":"FeatureCollection","features":[]}"#.utf8)
    }

    /// The three sources as GeoJSON files. MapLibre reads and parses a
    /// source from its URL on its own threads; a shape set from data is
    /// encoded and converted on the main thread, which took about 0.4 s
    /// when the map opened.
    struct Files: Equatable, Sendable {
        let tables: URL
        let numbers: URL
        let labels: URL
    }

    /// Where the files go: a folder of this launch in Caches. Each call
    /// writes new names, so MapLibre never keeps an older file of the same
    /// URL.
    nonisolated(unsafe) private static var filesFolder: URL?
    private static let filesLock = NSLock()

    /// Writes the output as GeoJSON files, or returns nil when it cannot
    /// (the caller then sets the shapes from data). Runs off the main thread.
    static func writeFiles(_ output: Output, fileManager: FileManager = .default) -> Files? {
        filesLock.lock()
        defer { filesLock.unlock() }
        let folder: URL
        if let existing = filesFolder {
            folder = existing
        } else {
            guard let caches = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
            let parent = caches.appending(path: "venue-tables", directoryHint: .isDirectory)
            // Files of earlier launches are no longer read.
            try? fileManager.removeItem(at: parent)
            folder = parent.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            filesFolder = folder
        }
        do {
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            let stem = UUID().uuidString
            func write(_ collection: [String: Any], _ name: String) throws -> URL {
                let url = folder.appending(path: "\(stem)-\(name).geojson", directoryHint: .notDirectory)
                try data(collection).write(to: url, options: .atomic)
                return url
            }
            return Files(
                tables: try write(output.tables, "tables"),
                numbers: try write(output.numbers, "numbers"),
                labels: try write(output.labels, "labels")
            )
        } catch {
            return nil
        }
    }
}

/// The size of a label in a style whose `size` property is its em in
/// metres: the label covers the same ground at every zoom up to `fullZoom`,
/// grows more slowly for one zoom, and then stops at the size of `capZoom`.
/// A port of `geo_text_size` in `Tools/MapPreview/make_styles.py`.
enum VenueLabelSize {
    /// Screen points per metre at zoom 0, at the venue's latitude: MapLibre
    /// draws the world 512 points wide at zoom 0.
    static let pointsPerMeterAtZoom0 = 512 / (40_075_016.686 * cos(35.6304 * .pi / 180))

    static let fullZoom = 19.0
    static let capZoom = 19.5

    static func points(em: Double, zoom: Double) -> Double {
        let full = pow(2, fullZoom)
        let scale =
            zoom <= fullZoom
            ? pow(2, zoom)
            : full + (pow(2, capZoom) - full) * (pow(2, min(zoom - fullZoom, 1)) - 1)
        return em * pointsPerMeterAtZoom0 * scale
    }
}

/// Circles of free room, in campus metres.
struct LabelCircle: Equatable {
    let center: CGPoint
    let radius: CGFloat
}

/// The tables of a venue as quadrilaterals in campus metres, in a grid of
/// buckets for distance queries.
struct VenueTableIndex {
    private static let bucket: CGFloat = 4
    private var buckets: [Key: [[CGPoint]]] = [:]

    private struct Key: Hashable {
        let x: Int
        let y: Int
    }

    init(venue: BigSightVenuePlacement) {
        for table in venue.scene.tables {
            guard let transform = venue.transform(for: table.id) else { continue }
            let rect = CGRect(origin: table.origin, size: venue.scene.tableSize)
            let quad = [
                CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY),
            ].map { $0.applying(transform) }
            insert(quad)
        }
    }

    init(quads: [[CGPoint]]) {
        quads.forEach { insert($0) }
    }

    private mutating func insert(_ quad: [CGPoint]) {
        let xs = quad.map(\.x)
        let ys = quad.map(\.y)
        for keyX in Self.cell(xs.min()!)...Self.cell(xs.max()!) {
            for keyY in Self.cell(ys.min()!)...Self.cell(ys.max()!) {
                buckets[Key(x: keyX, y: keyY), default: []].append(quad)
            }
        }
    }

    private static func cell(_ value: CGFloat) -> Int { Int((value / bucket).rounded(.down)) }

    /// The distance to the nearest table, or `limit` when none is nearer.
    func distance(from point: CGPoint, within limit: CGFloat) -> CGFloat {
        var nearest = limit
        for keyX in Self.cell(point.x - limit)...Self.cell(point.x + limit) {
            for keyY in Self.cell(point.y - limit)...Self.cell(point.y + limit) {
                for quad in buckets[Key(x: keyX, y: keyY)] ?? [] {
                    if PlanarGeometry.contains(quad, point) { return 0 }
                    nearest = min(nearest, PlanarGeometry.distance(from: point, toRing: quad))
                }
            }
        }
        return nearest
    }
}

/// The halls of the base map in campus metres: inner walls, levels, the
/// name's anchor and the short code.
struct BaseMapHalls {
    var rings: [String: [CGPoint]] = [:]
    var levels: [String: [Int]] = [:]
    var codes: [String: String] = [:]
    var names: [String: String] = [:]
    var labelPoints: [String: CGPoint] = [:]

    init(_ baseMap: [String: Any], language: String) {
        let features = (baseMap["features"] as? [[String: Any]]) ?? []
        for feature in features {
            guard let properties = feature["properties"] as? [String: Any],
                let id = properties["id"] as? String,
                let geometry = feature["geometry"] as? [String: Any]
            else { continue }
            switch properties["class"] as? String {
            case "hall":
                levels[id] = properties["levels"] as? [Int]
                codes[id] = properties["hall"] as? String
                if let name = properties["name"] as? [String: Any] {
                    names[id] = VenueBaseMap.label(for: name, language: language)
                }
                if let outer = (geometry["coordinates"] as? [[[Double]]])?.first {
                    rings[id] = outer.dropLast().map(Self.campusPoint)
                }
            case "label":
                if let hall = properties["labelFor"] as? String,
                    let point = geometry["coordinates"] as? [Double]
                {
                    labelPoints[hall] = Self.campusPoint(point)
                }
            default:
                continue
            }
        }
    }

    private static func campusPoint(_ lngLat: [Double]) -> CGPoint {
        BigSightCampusLayout.project(GeographicCoordinate(latitude: lngLat[1], longitude: lngLat[0]))
    }
}

enum PlanarGeometry {
    static func contains(_ ring: [CGPoint], _ point: CGPoint) -> Bool {
        var inside = false
        var j = ring.count - 1
        for i in ring.indices {
            let a = ring[i]
            let b = ring[j]
            if (a.y > point.y) != (b.y > point.y),
                point.x < (b.x - a.x) * (point.y - a.y) / (b.y - a.y) + a.x
            {
                inside.toggle()
            }
            j = i
        }
        return inside
    }

    /// Whether the ring has the edge between these two corners, in either
    /// direction.
    static func hasEdge(_ ring: [CGPoint], _ a: CGPoint, _ b: CGPoint) -> Bool {
        ring.indices.contains { index in
            let start = ring[index]
            let end = ring[(index + 1) % ring.count]
            return (start == a && end == b) || (start == b && end == a)
        }
    }

    static func distance(from point: CGPoint, toRing ring: [CGPoint]) -> CGFloat {
        var nearest = CGFloat.infinity
        for index in ring.indices {
            nearest = min(nearest, distance(from: point, toSegment: ring[index], ring[(index + 1) % ring.count]))
        }
        return nearest
    }

    static func distance(from point: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        let t = lengthSquared == 0 ? 0 : max(0, min(1, ((point.x - a.x) * dx + (point.y - a.y) * dy) / lengthSquared))
        return hypot(point.x - a.x - t * dx, point.y - a.y - t * dy)
    }
}
