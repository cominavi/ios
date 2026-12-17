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
            /// A block letter smaller than its hall's letters, drawn only
            /// from the zoom at which it is readable.
            case smallBlock = "blockSmall"
            case hallCode
        }

        let kind: Kind
        let text: String
        let center: CGPoint
        /// The em in metres.
        let em: CGFloat
        let levels: [Int]
        /// The block a block letter names.
        var blockID: Int? = nil
    }

    /// Block letters: the largest em they take, and the smallest a letter
    /// may shrink to before its run goes without one (11.6 points from zoom
    /// 19.5, where the small letters appear).
    static let blockMaximumEm: CGFloat = 3.0
    static let blockMinimumEm: CGFloat = 1.0
    /// The smallest em of a hall's letters: 11.5 points at zoom 19. A run
    /// with no room at it takes a small letter of its own instead of
    /// shrinking the hall (cominavi/cominavi#107 review of the West halls).
    static let blockReadableEm: CGFloat = 1.4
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
            var properties: [String: Any] = [
                "kind": label.kind.rawValue,
                "label": label.text,
                "size": Double(label.em),
                "levels": label.levels,
            ]
            // The check of the letters reads it (`VenueTablePlacementTests`).
            if let blockID = label.blockID { properties["block"] = blockID }
            return pointFeature(at: label.center, properties: properties)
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

    /// One run's possible letter spots: a start on the run's outline and
    /// the direction away from the run, and the end of the run it serves.
    private struct Candidate {
        let origin: CGPoint
        let direction: CGVector
        /// 0 and 1 are the two ends along the run; 2 and 3 the sides of a
        /// square run. A wall row's spots beside an end serve that end.
        let end: Int
    }

    /// A run of one block's tables in campus metres, ready for its letter.
    private struct LabelRun {
        let text: String
        let blockID: Int
        let hallID: String
        /// The outlines its letter may stand in: its hall's, and those of
        /// the halls on the same floor that its tables reach into across an
        /// open partition (C109's ハ and ス).
        let rooms: [[CGPoint]]
        let candidates: [Candidate]
        /// Places, not tables: two ends need a run of four or more.
        let length: Int
        /// The largest em of each candidate alone, 0 for none.
        var fits: [CGFloat] = []
    }

    /// The sideways slides of a spot, in clearances: a wall row's axis is
    /// half a table from the wall, so its letter moves off the wall.
    static let blockSlides: [CGFloat] = [0, 0.5, -0.5, 1, -1]
    /// Wall rows of one block in one hall, with gaps up to this in metres
    /// (doors, alcoves), take letters as one run.
    static let wallLineGap: CGFloat = 25
    /// The sideways step in metres up to which wall rows still make one
    /// line: a hall wall steps around its pillars and alcoves.
    static let wallLineStep: CGFloat = 10

    /// Block letters (cominavi/cominavi#107 W3.4–W3.7, `docs/design/map-vector.md`):
    ///
    /// - A letter stands close beyond an end of its run, on the run's axis
    ///   or slid sideways off a wall, never beside the middle of a run. A
    ///   wall row may also have it on its open side at an end table.
    /// - A letter is nearer to a table of its own block than to any other.
    /// - Every run has a letter, and each end of a run of four or more places
    ///   has one where there is room. One letter in an aisle serves the runs
    ///   of its block on both sides.
    /// - Wall rows of one block along one wall of a hall are one run.
    /// - All letters of a hall have one size: the largest at which every run
    ///   has its letter.
    private static func blockLabels(
        venue: BigSightVenuePlacement,
        halls: BaseMapHalls,
        index: VenueTableIndex,
        placed: inout [LabelCircle]
    ) -> [LabelPlacement] {
        guard let registered = venue.registeredTables else { return [] }
        let scene = venue.scene
        let placedTables = scene.tables.filter { registered.groupByTable[$0.id] != nil }
        let tableSize = scene.tableSize

        func quad(_ table: CatalogMapTable) -> [CGPoint] {
            guard let transform = venue.transform(for: table.id) else { return [] }
            let rect = CGRect(origin: table.origin, size: tableSize)
            return [
                CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY),
            ].map { $0.applying(transform) }
        }
        // The run's long catalog axis in campus metres, by its middle
        // table's transform, and whether it is one table thick.
        func axis(_ run: [CatalogMapTable]) -> (CGVector, Bool)? {
            guard let transform = venue.transform(for: run[run.count / 2].id) else { return nil }
            let xs = run.map(\.origin.x)
            let ys = run.map(\.origin.y)
            let spanX = xs.max()! - xs.min()! + tableSize.width
            let spanY = ys.max()! - ys.min()! + tableSize.height
            let horizontal = spanX >= spanY
            let origin = CGPoint.zero.applying(transform)
            let ahead = (horizontal ? CGPoint(x: 1, y: 0) : CGPoint(x: 0, y: 1)).applying(transform)
            let length = max(hypot(ahead.x - origin.x, ahead.y - origin.y), .ulpOfOne)
            let thin = horizontal ? spanY <= 1.25 * tableSize.height : spanX <= 1.25 * tableSize.width
            return (CGVector(dx: (ahead.x - origin.x) / length, dy: (ahead.y - origin.y) / length), thin)
        }
        // The run's extent along `u` and across it.
        func extent(_ quads: [[CGPoint]], _ u: CGVector) -> (CGFloat, CGFloat, CGFloat, CGFloat) {
            var result = (CGFloat.infinity, -CGFloat.infinity, CGFloat.infinity, -CGFloat.infinity)
            for corner in quads.joined() {
                let along = corner.x * u.dx + corner.y * u.dy
                let across = -corner.x * u.dy + corner.y * u.dx
                result = (min(result.0, along), max(result.1, along), min(result.2, across), max(result.3, across))
            }
            return result
        }

        // Runs, with the wall rows of one line joined.
        var islands: [[CatalogMapTable]] = []
        var rows: [(tables: [CatalogMapTable], axis: CGVector, quads: [[CGPoint]], group: Int?)] = []
        for run in Self.runs(of: placedTables, tableSize: tableSize) {
            guard let (u, thin) = axis(run) else { continue }
            if thin || run.count == 1 {
                rows.append((run, u, run.map(quad), registered.groupByTable[run[run.count / 2].id]))
            } else {
                islands.append(run)
            }
        }
        var parent = Array(rows.indices)
        func root(_ index: Int) -> Int {
            var index = index
            while parent[index] != index {
                parent[index] = parent[parent[index]]
                index = parent[index]
            }
            return index
        }
        for i in rows.indices {
            for j in rows.indices
            where j > i && rows[i].tables[0].id.blockID == rows[j].tables[0].id.blockID && rows[i].group == rows[j].group {
                let one = rows[i]
                let other = rows[j]
                // A single table takes the axis of the row it may join.
                let u = one.tables.count > 1 || other.tables.count == 1 ? one.axis : other.axis
                if one.tables.count > 1, other.tables.count > 1,
                    abs(one.axis.dx * other.axis.dy - one.axis.dy * other.axis.dx) > 0.09
                {
                    continue
                }
                let a = extent(one.quads, u)
                let b = extent(other.quads, u)
                guard abs((a.2 + a.3) / 2 - (b.2 + b.3) / 2) <= wallLineStep else { continue }
                if max(b.0 - a.1, a.0 - b.1) <= wallLineGap {
                    parent[root(i)] = root(j)
                }
            }
        }
        var lines: [Int: [CatalogMapTable]] = [:]
        var lineOrder: [Int] = []
        for index in rows.indices {
            let key = root(index)
            if lines[key] == nil { lineOrder.append(key) }
            lines[key, default: []] += rows[index].tables
        }
        let allRuns = islands + lineOrder.compactMap { lines[$0] }

        var runs: [LabelRun] = []
        for run in allRuns {
            let middle = run[run.count / 2]
            guard let group = registered.groupByTable[middle.id], let (u, thin) = axis(run) else { continue }
            let v = CGVector(dx: -u.dy, dy: u.dx)
            let quads = run.map(quad)
            let (u0, u1, v0, v1) = extent(quads, u)
            func at(_ a: CGFloat, _ b: CGFloat) -> CGPoint {
                CGPoint(x: u.dx * a + v.dx * b, y: u.dy * a + v.dy * b)
            }
            // Each end on the line of its own end tables, as a wall line
            // may step sideways: the middle and half width across them.
            let pieces = quads.map { extent([$0], u) }
            func across(atEnd end: Int) -> (CGFloat, CGFloat) {
                let near = pieces.filter { end == 0 ? $0.0 <= u0 + 0.5 : $0.1 >= u1 - 0.5 }
                let low = near.map(\.2).min() ?? v0
                let high = near.map(\.3).max() ?? v1
                return ((low + high) / 2, (high - low) / 2)
            }
            let ends = [across(atEnd: 0), across(atEnd: 1)]
            let back = CGVector(dx: -u.dx, dy: -u.dy)
            var candidates = [
                Candidate(origin: at(u0, ends[0].0), direction: back, end: 0),
                Candidate(origin: at(u1, ends[1].0), direction: u, end: 1),
            ]
            let left = CGVector(dx: -v.dx, dy: -v.dy)
            if abs((u1 - u0) - (v1 - v0)) < 0.5 {
                candidates += [
                    Candidate(origin: at((u0 + u1) / 2, v0), direction: left, end: 2),
                    Candidate(origin: at((u0 + u1) / 2, v1), direction: v, end: 3),
                ]
            } else if thin {
                // Beside the end tables, on the open side; the wall side
                // fails the room test.
                for (end, a) in [(0, u0 + ends[0].1), (1, u1 - ends[1].1)] {
                    let (middle, half) = ends[end]
                    candidates += [
                        Candidate(origin: at(a, middle - half), direction: left, end: end),
                        Candidate(origin: at(a, middle + half), direction: v, end: end),
                    ]
                }
            }
            let hallID = registered.baseMapHallIDs[group]
            let levels = Set(halls.levels[hallID] ?? [])
            let beside = halls.rings.filter { id, ring in
                id != hallID && !levels.isDisjoint(with: halls.levels[id] ?? [])
                    && run.contains { venue.reaches($0, into: ring) }
            }
            let rooms = (halls.rings[hallID].map { [$0] } ?? []) + beside.keys.sorted().compactMap { beside[$0] }
            runs.append(
                LabelRun(
                    text: displayName(forBlock: middle.blockName),
                    blockID: middle.id.blockID,
                    hallID: hallID,
                    rooms: rooms,
                    candidates: candidates,
                    length: Set(run.map { "\($0.origin.x),\($0.origin.y)" }).count
                ))
        }

        func spot(_ run: LabelRun, _ candidate: Candidate, em: CGFloat, placed: [LabelCircle]) -> CGPoint? {
            let radius = clearance(em: em, characters: run.text.count)
            let distance = radius + blockGap
            let u = candidate.direction
            for slide in blockSlides {
                let center = CGPoint(
                    x: candidate.origin.x + u.dx * distance - u.dy * slide * radius,
                    y: candidate.origin.y + u.dy * distance + u.dx * slide * radius
                )
                let circle = LabelCircle(center: center, radius: radius)
                guard isFree(circle, rooms: run.rooms, index: index, placed: placed) else { continue }
                // Nearer to its own block than to any other.
                if let nearest = index.nearestBlock(to: center, within: distance + 2), nearest != run.blockID {
                    continue
                }
                return center
            }
            return nil
        }
        for number in runs.indices {
            runs[number].fits = runs[number].candidates.map { candidate in
                var em = blockMaximumEm
                while em >= blockMinimumEm - 0.001 {
                    if spot(runs[number], candidate, em: em, placed: []) != nil { return em }
                    em -= emStep
                }
                return 0
            }
        }

        var result: [LabelPlacement] = []
        let hallIDs = Array(Set(runs.map(\.hallID))).sorted()
        for hallID in hallIDs {
            let hallRuns = runs.filter { $0.hallID == hallID && ($0.fits.max() ?? 0) > 0 }
            guard let smallest = hallRuns.map({ $0.fits.max() ?? 0 }).min() else { continue }
            var em = max(smallest, blockReadableEm)
            var missingRuns: [Int] = []
            var chosen: [(run: Int, candidate: Int, center: CGPoint)] = []
            var letters: [(circle: LabelCircle, blockID: Int)] = []
            // Whether a letter of the run's block already stands at this end.
            func covered(_ run: LabelRun, _ candidate: Candidate) -> Bool {
                let radius = clearance(em: em, characters: run.text.count)
                let center = CGPoint(
                    x: candidate.origin.x + candidate.direction.dx * (radius + blockGap),
                    y: candidate.origin.y + candidate.direction.dy * (radius + blockGap)
                )
                return letters.contains {
                    $0.blockID == run.blockID
                        && hypot($0.circle.center.x - center.x, $0.circle.center.y - center.y) < 2 * radius + blockGap
                }
            }
            // One letter for every run, at one em: the runs with the fewest
            // ends first, each at the end that blocks the fewest others. A
            // run without a letter shrinks every letter of the hall.
            while true {
                chosen = []
                letters = []
                var circles = placed
                var alone: [(run: Int, candidate: Int, center: CGPoint)] = []
                for (number, run) in hallRuns.enumerated() {
                    for (index, candidate) in run.candidates.enumerated() where run.fits[index] + 0.001 >= em {
                        if let center = spot(run, candidate, em: em, placed: []) {
                            alone.append((number, index, center))
                        }
                    }
                }
                let radius = clearance(em: em, characters: 1)
                func blocking(_ spot: (run: Int, candidate: Int, center: CGPoint)) -> Int {
                    alone.filter {
                        $0.run != spot.run && hypot($0.center.x - spot.center.x, $0.center.y - spot.center.y) < 2 * radius
                    }.count
                }
                let order = hallRuns.indices.sorted { lhs, rhs in
                    let left = alone.filter { $0.run == lhs }.count
                    let right = alone.filter { $0.run == rhs }.count
                    return left != right ? left < right : hallRuns[lhs].candidates.count > hallRuns[rhs].candidates.count
                }
                var missing = false
                missingRuns = []
                for number in order {
                    let run = hallRuns[number]
                    let spots = alone.filter { $0.run == number }.sorted {
                        (blocking($0), $0.candidate) < (blocking($1), $1.candidate)
                    }
                    if spots.contains(where: { covered(run, run.candidates[$0.candidate]) }) { continue }
                    var found = false
                    for option in spots {
                        guard let center = spot(run, run.candidates[option.candidate], em: em, placed: circles) else { continue }
                        let circle = LabelCircle(center: center, radius: clearance(em: em, characters: run.text.count))
                        circles.append(circle)
                        letters.append((circle, run.blockID))
                        chosen.append((number, option.candidate, center))
                        found = true
                        break
                    }
                    if !found {
                        missing = true
                        missingRuns.append(number)
                    }
                }
                if missing, em > blockReadableEm + 0.001 {
                    em = ((em - emStep) * 10).rounded() / 10
                    continue
                }
                placed = circles
                break
            }
            // The other end of every run of four or more places.
            var ends = Set(chosen.map { "\($0.run).\(hallRuns[$0.run].candidates[$0.candidate].end)" })
            for (number, run) in hallRuns.enumerated() where run.length >= 4 {
                for (index, candidate) in run.candidates.enumerated() where run.fits[index] + 0.001 >= em {
                    let key = "\(number).\(candidate.end)"
                    guard !ends.contains(key) else { continue }
                    if covered(run, candidate) {
                        ends.insert(key)
                        continue
                    }
                    guard let center = spot(run, candidate, em: em, placed: placed) else { continue }
                    let circle = LabelCircle(center: center, radius: clearance(em: em, characters: run.text.count))
                    placed.append(circle)
                    letters.append((circle, run.blockID))
                    chosen.append((number, index, center))
                    ends.insert(key)
                }
            }
            chosen = mergedAcrossAisles(chosen, runs: hallRuns, em: em, index: index, placed: &placed, moving: true)
            chosen = alignedInAisles(chosen, runs: hallRuns, em: em, index: index, placed: &placed)
            chosen = mergedAcrossAisles(chosen, runs: hallRuns, em: em, index: index, placed: &placed, moving: false)
            for (number, _, center) in chosen {
                let run = hallRuns[number]
                result.append(
                    LabelPlacement(
                        kind: .block,
                        text: run.text,
                        center: center,
                        em: (em * 10).rounded() / 10,
                        levels: halls.levels[run.hallID] ?? [VenueStyleFilter.defaultLevel],
                        blockID: run.blockID
                    ))
            }
            // A run with no room at the hall's em: a smaller letter of its
            // own, shown from zoom 19.5, when its block has a letter at the
            // hall's em; otherwise a letter at the hall's em at its roomiest
            // end, so that no block goes without a letter at zoom 19.
            for number in missingRuns where !chosen.contains(where: { $0.run == number }) {
                let run = hallRuns[number]
                let levels = halls.levels[run.hallID] ?? [VenueStyleFilter.defaultLevel]
                if letters.contains(where: { $0.blockID == run.blockID }) {
                    var small = ((em - emStep) * 10).rounded() / 10
                    var center: CGPoint?
                    while center == nil, small >= blockMinimumEm - 0.001 {
                        let circles = placed
                        for candidate in run.candidates where center == nil {
                            center = spot(run, candidate, em: small, placed: circles)
                        }
                        if center == nil { small = ((small - emStep) * 10).rounded() / 10 }
                    }
                    guard let center else { continue }
                    placed.append(LabelCircle(center: center, radius: clearance(em: small, characters: run.text.count)))
                    result.append(
                        LabelPlacement(
                            kind: .smallBlock, text: run.text, center: center, em: small, levels: levels, blockID: run.blockID))
                } else {
                    let radius = clearance(em: em, characters: run.text.count)
                    let spots = run.candidates.map { candidate in
                        CGPoint(
                            x: candidate.origin.x + candidate.direction.dx * (radius + blockGap),
                            y: candidate.origin.y + candidate.direction.dy * (radius + blockGap))
                    }
                    let own = spots.filter { index.nearestBlock(to: $0, within: radius + blockGap + 2) == run.blockID }
                    guard
                        let center = (own.isEmpty ? spots : own).max(by: {
                            index.distance(from: $0, within: 20) < index.distance(from: $1, within: 20)
                        })
                    else { continue }
                    placed.append(LabelCircle(center: center, radius: radius))
                    letters.append((LabelCircle(center: center, radius: radius), run.blockID))
                    result.append(
                        LabelPlacement(
                            kind: .block, text: run.text, center: center, em: (em * 10).rounded() / 10, levels: levels,
                            blockID: run.blockID))
                }
            }
        }
        return result
    }

    /// The distance under which two letters of one block share an aisle:
    /// two letters with their gaps, side by side.
    static func aisleShare(em: CGFloat) -> CGFloat {
        4 * clearance(em: em, characters: 1) + 2 * blockGap
    }

    /// One letter serves both runs of a block across an aisle (cominavi/cominavi#107
    /// review of the West halls): two letters of one block closer than
    /// `aisleShare`, at the ends of two runs across an aisle or a gap in a
    /// wall row, become one letter: in the middle when it is free, nearest
    /// to its block, and on a line with as many letters of the aisle as
    /// either of the two (`moving`); otherwise the one on the aisle's line
    /// stays, or, when neither is, the one whose run has no other letter.
    private static func mergedAcrossAisles(
        _ chosen: [(run: Int, candidate: Int, center: CGPoint)],
        runs: [LabelRun],
        em: CGFloat,
        index: VenueTableIndex,
        placed: inout [LabelCircle],
        moving: Bool
    ) -> [(run: Int, candidate: Int, center: CGPoint)] {
        var result = chosen
        let share = aisleShare(em: em)
        func without(_ points: [CGPoint]) -> [LabelCircle] {
            placed.filter { circle in !points.contains { hypot(circle.center.x - $0.x, circle.center.y - $0.y) < 0.001 } }
        }
        var merged = true
        while merged {
            merged = false
            search: for i in result.indices {
                for j in result.indices where j > i {
                    let one = result[i]
                    let other = result[j]
                    let run = runs[one.run]
                    guard run.blockID == runs[other.run].blockID else { continue }
                    let gap = CGVector(dx: other.center.x - one.center.x, dy: other.center.y - one.center.y)
                    let distance = hypot(gap.dx, gap.dy)
                    guard distance < share else { continue }
                    let radius = clearance(em: em, characters: run.text.count)
                    let middle = CGPoint(x: one.center.x + gap.dx / 2, y: one.center.y + gap.dy / 2)
                    let rest = without([one.center, other.center])
                    // The letters of other blocks in this aisle that stand on
                    // one line with a point, across the run's way.
                    let way = run.candidates[one.candidate].direction
                    let reach = clearance(em: em, characters: 1)
                    func inLine(_ point: CGPoint) -> Int {
                        result.indices.filter { k in
                            guard k != i, k != j, runs[result[k].run].blockID != run.blockID else { return false }
                            let offset = CGVector(dx: result[k].center.x - point.x, dy: result[k].center.y - point.y)
                            let along = offset.dx * way.dx + offset.dy * way.dy
                            let across = offset.dx * way.dy - offset.dy * way.dx
                            return abs(along) < reach && abs(across) < 30
                        }.count
                    }
                    let middleFits =
                        moving && isFree(LabelCircle(center: middle, radius: radius), rooms: run.rooms, index: index, placed: rest)
                        && index.nearestBlock(to: middle, within: 30) == run.blockID
                    let keepOne = inLine(one.center)
                    let keepOther = inLine(other.center)
                    if middleFits, inLine(middle) >= max(keepOne, keepOther) {
                        placed = rest + [LabelCircle(center: middle, radius: radius)]
                        result[i].center = middle
                        result.remove(at: j)
                    } else if keepOne != keepOther {
                        // Keep the letter that stands on its aisle's line.
                        let drop = keepOne > keepOther ? j : i
                        placed = without([result[drop].center])
                        result.remove(at: drop)
                    } else {
                        // Keep the letter whose run has no other one.
                        let oneAlone = !result.indices.contains { $0 != i && result[$0].run == one.run }
                        let drop = oneAlone ? j : i
                        placed = without([result[drop].center])
                        result.remove(at: drop)
                    }
                    merged = true
                    break search
                }
            }
        }
        return result
    }

    /// Letters in one aisle stand on one line (cominavi/cominavi#107): the
    /// letters whose runs point the same way and whose distances along that
    /// way differ by less than a clearance form a row, and the row moves to
    /// the line on which the most of them stay free and nearest to their own
    /// block. A letter that cannot move keeps its place.
    private static func alignedInAisles(
        _ chosen: [(run: Int, candidate: Int, center: CGPoint)],
        runs: [LabelRun],
        em: CGFloat,
        index: VenueTableIndex,
        placed: inout [LabelCircle]
    ) -> [(run: Int, candidate: Int, center: CGPoint)] {
        guard chosen.count > 1 else { return chosen }
        var result = chosen
        let reach = clearance(em: em, characters: 1)
        // The axis of the first letter's run; letters at right angles to it
        // (beside a wall row's end) take no part.
        let reference = runs[chosen[0].run].candidates[chosen[0].candidate].direction
        var axes: [CGVector] = []
        var members: [Int] = []
        for (number, letter) in chosen.enumerated() {
            let direction = runs[letter.run].candidates[letter.candidate].direction
            let cross = direction.dx * reference.dy - direction.dy * reference.dx
            guard abs(cross) <= 0.09 else { continue }
            let sign: CGFloat = direction.dx * reference.dx + direction.dy * reference.dy >= 0 ? 1 : -1
            axes.append(CGVector(dx: direction.dx * sign, dy: direction.dy * sign))
            members.append(number)
        }
        guard members.count > 1 else { return chosen }
        // One mean axis, so every row is measured the same way.
        let sum = axes.reduce(CGVector.zero) { CGVector(dx: $0.dx + $1.dx, dy: $0.dy + $1.dy) }
        let length = max(hypot(sum.dx, sum.dy), .ulpOfOne)
        let axis = CGVector(dx: sum.dx / length, dy: sum.dy / length)
        func along(_ point: CGPoint) -> CGFloat { point.x * axis.dx + point.y * axis.dy }

        // Rows: sorted along the axis, split where two letters are a
        // clearance apart.
        let sorted = members.sorted { along(chosen[$0].center) < along(chosen[$1].center) }
        var rows: [[Int]] = [[sorted[0]]]
        for number in sorted.dropFirst() {
            if along(chosen[number].center) - along(chosen[rows[rows.count - 1].last!].center) <= reach {
                rows[rows.count - 1].append(number)
            } else {
                rows.append([number])
            }
        }
        for row in rows where row.count > 1 {
            let positions = row.map { along(result[$0].center) }
            let mean = positions.reduce(0, +) / CGFloat(positions.count)
            // The moved centre of a letter, if it stays free and nearest to
            // its own block there.
            func moved(_ number: Int, to line: CGFloat, others: [LabelCircle]) -> CGPoint? {
                let letter = result[number]
                let run = runs[letter.run]
                let shift = line - along(letter.center)
                if abs(shift) < 0.001 { return letter.center }
                guard abs(shift) <= reach else { return nil }
                let center = CGPoint(x: letter.center.x + axis.dx * shift, y: letter.center.y + axis.dy * shift)
                let radius = clearance(em: em, characters: run.text.count)
                guard isFree(LabelCircle(center: center, radius: radius), rooms: run.rooms, index: index, placed: others)
                else { return nil }
                if let nearest = index.nearestBlock(to: center, within: radius + blockGap + 2), nearest != run.blockID {
                    return nil
                }
                return center
            }
            let own = row.map {
                LabelCircle(center: result[$0].center, radius: clearance(em: em, characters: runs[result[$0].run].text.count))
            }
            let others = placed.filter { !own.contains($0) }
            // The line with the most letters on it: the middle of the row
            // first, then each letter's own line, then every 0.1 m between.
            let low = positions.min()!
            let high = positions.max()!
            let steps = Int(((high - low) / 0.1).rounded(.down))
            let lines = [mean] + positions + (0...steps).map { low + CGFloat($0) * 0.1 }
            var best: (line: CGFloat, count: Int, shift: CGFloat)?
            for line in lines {
                let fits = row.filter { moved($0, to: line, others: others) != nil }
                let shift = row.map { abs(along(result[$0].center) - line) }.reduce(0, +)
                if best == nil || fits.count > best!.count || (fits.count == best!.count && shift < best!.shift) {
                    best = (line, fits.count, shift)
                }
            }
            guard let line = best?.line else { continue }
            for number in row {
                let old = LabelCircle(
                    center: result[number].center, radius: clearance(em: em, characters: runs[result[number].run].text.count))
                let rest = placed.filter { $0 != old }
                guard let center = moved(number, to: line, others: rest) else { continue }
                placed = rest + [LabelCircle(center: center, radius: old.radius)]
                result[number].center = center
            }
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

/// The tables of a venue as quadrilaterals in campus metres, with their
/// blocks, in a grid of buckets for distance queries.
struct VenueTableIndex {
    private static let bucket: CGFloat = 4
    private var buckets: [Key: [Int]] = [:]
    private var quads: [[CGPoint]] = []
    private var blockIDs: [Int] = []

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
            insert(quad, blockID: table.id.blockID)
        }
    }

    init(quads: [[CGPoint]]) {
        quads.forEach { insert($0, blockID: -1) }
    }

    private mutating func insert(_ quad: [CGPoint], blockID: Int) {
        let number = quads.count
        quads.append(quad)
        blockIDs.append(blockID)
        let xs = quad.map(\.x)
        let ys = quad.map(\.y)
        for keyX in Self.cell(xs.min()!)...Self.cell(xs.max()!) {
            for keyY in Self.cell(ys.min()!)...Self.cell(ys.max()!) {
                buckets[Key(x: keyX, y: keyY), default: []].append(number)
            }
        }
    }

    private static func cell(_ value: CGFloat) -> Int { Int((value / bucket).rounded(.down)) }

    /// The tables whose buckets lie within `limit` of the point; a table can
    /// come more than once.
    private func nearby(_ point: CGPoint, within limit: CGFloat) -> [Int] {
        var result: [Int] = []
        for keyX in Self.cell(point.x - limit)...Self.cell(point.x + limit) {
            for keyY in Self.cell(point.y - limit)...Self.cell(point.y + limit) {
                result += buckets[Key(x: keyX, y: keyY)] ?? []
            }
        }
        return result
    }

    private func distance(from point: CGPoint, to number: Int) -> CGFloat {
        let quad = quads[number]
        return PlanarGeometry.contains(quad, point) ? 0 : PlanarGeometry.distance(from: point, toRing: quad)
    }

    /// The distance to the nearest table, or `limit` when none is nearer.
    func distance(from point: CGPoint, within limit: CGFloat) -> CGFloat {
        var nearest = limit
        for number in nearby(point, within: limit) {
            nearest = min(nearest, distance(from: point, to: number))
            if nearest == 0 { return 0 }
        }
        return nearest
    }

    /// The block of the nearest table within `limit`, or nil.
    func nearestBlock(to point: CGPoint, within limit: CGFloat) -> Int? {
        var nearest: (distance: CGFloat, blockID: Int)?
        for number in nearby(point, within: limit) {
            let distance = distance(from: point, to: number)
            if distance < nearest?.distance ?? limit {
                nearest = (distance, blockIDs[number])
            }
        }
        return nearest?.blockID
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
