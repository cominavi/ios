import CoreGraphics
import SpriteKit
import XCTest

@testable import ComiNavi

/// Where Am I, shared locations and "Show on map" on the vector map
/// (cominavi/cominavi#84): a GPS fix inside each hall of the base map resolves
/// to that hall and its level, the marker sits on the fix, and the map changes
/// to the level of the space it shows.
///
/// No Comiket yet has tables on 4F, so a synthetic registration puts a 3 × 3
/// block of tables inside each of the 16 base map halls.
@MainActor
final class WhereAmIVectorMapTests: XCTestCase {
    // MARK: GPS in every hall

    func testAFixInsideEveryHallResolvesToThatHallAndItsLevelWithTheMarkerOnTheFix() throws {
        let fixture = try Fixture()
        XCTAssertEqual(fixture.footprints.halls.count, 16)
        for hall in fixture.footprints.halls {
            let point = try XCTUnwrap(fixture.interiorPoints[hall.id], hall.id)
            let level = try XCTUnwrap(hall.levels.min())
            let user = try XCTUnwrap(fixture.gpsUser(at: point, shownLevel: level), hall.id)
            XCTAssertEqual(fixture.hallID(of: user), hall.id, hall.id)
            XCTAssertEqual(fixture.levels(of: user), hall.levels, hall.id)
            XCTAssertLessThan(try fixture.markerDistance(user, from: point), 0.01, hall.id)
        }
    }

    /// A phone reports no floor at Big Sight. Where a hall on 4F lies above one
    /// on 1F, the fix takes the hall on the shown level, else the lower one.
    func testAFixUnderAHallOnFourFTakesTheHallOnTheShownLevel() throws {
        let fixture = try Fixture()
        for (upper, lower) in [("hall.s3", "hall.s1"), ("hall.s4", "hall.s2")] {
            let point = try XCTUnwrap(fixture.interiorPoints[upper])
            XCTAssertEqual(fixture.footprints.halls(containing: point).map(\.id).sorted(), [lower, upper].sorted())

            let onFourF = try XCTUnwrap(fixture.gpsUser(at: point, shownLevel: 4))
            XCTAssertEqual(fixture.hallID(of: onFourF), upper)
            let onOneF = try XCTUnwrap(fixture.gpsUser(at: point, shownLevel: 1))
            XCTAssertEqual(fixture.hallID(of: onOneF), lower)
            let onTwoF = try XCTUnwrap(fixture.gpsUser(at: point, shownLevel: 2))
            XCTAssertEqual(fixture.hallID(of: onTwoF), lower)
            for user in [onFourF, onOneF, onTwoF] {
                XCTAssertLessThan(try fixture.markerDistance(user, from: point), 0.01)
            }
        }
    }

    /// A fix in a hall on another level than the shown one still names that
    /// hall: East 1 is on 1F only.
    func testAFixInAHallOnOnlyOneLevelIgnoresTheShownLevel() throws {
        let fixture = try Fixture()
        let point = try XCTUnwrap(fixture.interiorPoints["hall.e1"])
        let user = try XCTUnwrap(fixture.gpsUser(at: point, shownLevel: 4))
        XCTAssertEqual(fixture.hallID(of: user), "hall.e1")
    }

    /// The bundled C108 registration and real C108 tables: a fix inside each
    /// hall it registers resolves to a table of that hall.
    func testAFixInsideEachC108HallResolvesToThatHall() throws {
        let (halls, scenes) = VenueTablePlacementTests.c108Scenes()
        let registration = try XCTUnwrap(TableRegistration.bundled(comiketNo: 108))
        let campus = try XCTUnwrap(
            BigSightCampusLayout.make(day: 1, halls: halls, scenes: scenes, registration: registration)
        )
        let venues = campus.venues.map { WhereAmIVenueOption(displayName: $0.scene.name, placement: $0) }
        let footprints = VenueHallFootprints.bundled
        let registered = Set(registration.halls.map(\.baseMapHallID))
        XCTAssertEqual(registered, ["hall.e1", "hall.e2", "hall.e3", "hall.e7", "hall.w1", "hall.w2", "hall.s1", "hall.s2"])
        for hallID in registered.sorted() {
            let hall = try XCTUnwrap(footprints.halls.first { $0.id == hallID })
            let point = try XCTUnwrap(Fixture.interiorPoint(of: hall))
            let user = try XCTUnwrap(
                WhereAmIResolver.gpsLocatedUser(from: Fixture.reading(at: point), headingDegrees: nil, venues: venues, shownLevel: 1),
                hallID
            )
            let venue = try XCTUnwrap(venues.first { $0.id == user.sceneID.mapID })
            let table = try XCTUnwrap(venue.placement.scene.tableByID[user.tableID])
            XCTAssertEqual(registration.hall(for: table, mapID: user.sceneID.mapID)?.baseMapHallID, hallID)
            let marker = user.point.applying(try XCTUnwrap(venue.placement.transform(for: user.tableID)))
            XCTAssertLessThan(hypot(marker.x - point.x, marker.y - point.y), 0.01, hallID)
        }
    }

    /// C108 and C104 register no tables on 4F. With 4F shown, a fix in a 4F
    /// hall stays on 4F with no hall, instead of taking a table of the 1F
    /// hall under it; with 1F shown it takes that hall.
    func testAFixInAFourFHallWithoutTablesKeepsTheLevel() async throws {
        let (halls, scenes) = VenueTablePlacementTests.c108Scenes()
        let c108 = try XCTUnwrap(TableRegistration.bundled(comiketNo: 108))
        let c108Campus = try XCTUnwrap(
            BigSightCampusLayout.make(day: 1, halls: halls, scenes: scenes, registration: c108)
        )
        var cases = [(name: "C108", campus: c108Campus, registration: c108)]
        if DemoCatalogSource.bundledResourceDirectory != nil {
            let c104Campus = try await VenueTablePlacementTests.c104Campus()
            cases.append(("C104", c104Campus, try XCTUnwrap(TableRegistration.bundled(comiketNo: 104))))
        }
        let footprints = VenueHallFootprints.bundled
        for (name, campus, registration) in cases {
            let venues = campus.venues.map { WhereAmIVenueOption(displayName: $0.scene.name, placement: $0) }
            let registered = Set(registration.halls.map(\.baseMapHallID))
            var checked = 0
            for upper in footprints.halls where upper.levels == [4] && !registered.contains(upper.id) {
                let point = try XCTUnwrap(Fixture.interiorPoint(of: upper))
                guard let lower = footprints.halls(containing: point).first(where: { registered.contains($0.id) }) else {
                    continue
                }
                let label = "\(name) \(upper.id) over \(lower.id)"
                let onFourF = try XCTUnwrap(
                    WhereAmIResolver.gpsLocatedUser(
                        from: Fixture.reading(at: point), headingDegrees: nil, venues: venues, shownLevel: 4),
                    label
                )
                XCTAssertNil(onFourF.hallOfFix, label)
                let onOneF = try XCTUnwrap(
                    WhereAmIResolver.gpsLocatedUser(
                        from: Fixture.reading(at: point), headingDegrees: nil, venues: venues, shownLevel: 1),
                    label
                )
                XCTAssertEqual(onOneF.hallOfFix, lower.id, label)
                checked += 1
            }
            XCTAssertGreaterThan(checked, 0, name)
        }
    }

    /// The raster map has no registered tables, so the base map halls play no
    /// part and the fix resolves as before.
    func testTheRasterMapIgnoresTheHalls() {
        let footprints = VenueHallFootprints.bundled
        let venue = BigSightVenuePlacement(
            kind: .west,
            scene: CatalogMapScene(
                id: .init(day: 1, mapID: 1), name: "West", size: CGSize(width: 400, height: 400),
                tableSize: CGSize(width: 40, height: 40),
                tables: [CatalogMapTable(id: .init(blockID: 1, spaceNumber: 1), blockName: "A", origin: .zero, orientation: .aLeft)]
            ),
            coordinate: BigSightCampusLayout.westBuilding,
            center: BigSightCampusLayout.project(BigSightCampusLayout.westBuilding),
            rotation: 0,
            metersPerMapPoint: 0.1
        )
        for hall in footprints.halls {
            XCTAssertNil(venue.nearestTable(toCampus: venue.center, in: hall), hall.id)
        }
        let user = WhereAmIResolver.gpsLocatedUser(
            from: Fixture.reading(at: venue.center),
            headingDegrees: nil,
            venues: [WhereAmIVenueOption(displayName: "West", placement: venue)],
            shownLevel: 4,
            halls: footprints
        )
        XCTAssertEqual(user?.tableID, .init(blockID: 1, spaceNumber: 1))
    }

    // MARK: The map follows the level

    func testWhereAmIChangesToTheLevelOfTheSpace() async throws {
        let fixture = try Fixture()
        let model = try fixture.model()
        let venues = try await model.whereAmIVenues()
        XCTAssertEqual(model.venueLevel, 1)

        let west = try XCTUnwrap(venues.first { $0.id == Fixture.westMapID })
        let upper = try XCTUnwrap(fixture.table(in: "hall.w3", of: west.placement.scene))
        model.locateUser(WhereAmIResolver.locatedUser(at: upper, in: west, subspace: nil, headingDegrees: nil, locationReading: nil))
        XCTAssertEqual(model.venueLevel, 4)

        let east = try XCTUnwrap(venues.first { $0.id == 1 })
        let lower = try XCTUnwrap(fixture.table(in: "hall.e1", of: east.placement.scene))
        model.locateUser(WhereAmIResolver.locatedUser(at: lower, in: east, subspace: nil, headingDegrees: nil, locationReading: nil))
        XCTAssertEqual(model.venueLevel, 1)
    }

    /// GPS updates change the level only when the attendee walks into a hall
    /// on another level, so a level they chose stays while they stay put.
    func testGPSUpdatesKeepAChosenLevelUntilTheHallChangesLevel() async throws {
        let fixture = try Fixture()
        let model = try fixture.model()
        let venues = try await model.whereAmIVenues()

        let w1 = try XCTUnwrap(fixture.interiorPoints["hall.w1"])
        let first = try XCTUnwrap(fixture.gpsUser(at: w1, shownLevel: model.venueLevel, venues: venues))
        model.updateGPSLocatedUser(first)
        XCTAssertEqual(model.venueLevel, 1)

        model.select(level: 2)
        let again = try XCTUnwrap(fixture.gpsUser(at: w1, shownLevel: model.venueLevel, venues: venues))
        XCTAssertEqual(fixture.hallID(of: again), "hall.w1")
        model.updateGPSLocatedUser(again)
        XCTAssertEqual(model.venueLevel, 2)

        // Up the escalator: a fix that only West 3 holds.
        let w3 = try XCTUnwrap(fixture.pointOnlyIn("hall.w3"))
        let upstairs = try XCTUnwrap(fixture.gpsUser(at: w3, shownLevel: model.venueLevel, venues: venues))
        XCTAssertEqual(fixture.hallID(of: upstairs), "hall.w3")
        model.updateGPSLocatedUser(upstairs)
        XCTAssertEqual(model.venueLevel, 4)
    }

    /// A fix outside every hall (a 2F bridge, a plaza) names the nearest
    /// space but keeps the shown level; the level changes once the fix enters
    /// a hall (cominavi/ios#133 review).
    func testAGPSFixOutsideEveryHallKeepsTheLevel() async throws {
        let fixture = try Fixture()
        let model = try fixture.model()
        let venues = try await model.whereAmIVenues()
        model.select(level: 2)

        let e1 = try XCTUnwrap(fixture.interiorPoints["hall.e1"])
        let w1 = try XCTUnwrap(fixture.interiorPoints["hall.w1"])
        let between = CGPoint(x: (e1.x + w1.x) / 2, y: (e1.y + w1.y) / 2)
        XCTAssertTrue(fixture.footprints.halls(containing: between).isEmpty)
        let outside = try XCTUnwrap(fixture.gpsUser(at: between, shownLevel: model.venueLevel, venues: venues))
        XCTAssertNil(outside.hallOfFix)
        model.updateGPSLocatedUser(outside)
        XCTAssertEqual(model.locatedUser, outside)
        XCTAssertEqual(model.venueLevel, 2)

        let inside = try XCTUnwrap(fixture.gpsUser(at: e1, shownLevel: model.venueLevel, venues: venues))
        XCTAssertEqual(inside.hallOfFix, "hall.e1")
        model.updateGPSLocatedUser(inside)
        XCTAssertEqual(model.venueLevel, 1)
    }

    // MARK: Shared locations and "Show on map"

    /// A friend's link and Shared Plans' "Show on map" both arrive as a
    /// `SharedComiketLocation` and open on the level of the space.
    func testASharedLocationOpensOnTheLevelOfItsSpace() async throws {
        let fixture = try Fixture()
        let model = try fixture.model()
        let scene = try XCTUnwrap(fixture.scenes[Fixture.westMapID])

        for (hallID, level) in [("hall.w3", 4), ("hall.w1", 1), ("hall.w4", 4), ("hall.w2", 1)] {
            let table = try XCTUnwrap(fixture.table(in: hallID, of: scene))
            let sent = try XCTUnwrap(
                SharedComiketLocation(eventNumber: Fixture.eventNumber, sceneID: scene.id, tableID: table.id, subspace: 1)
            )
            let received = try XCTUnwrap(SharedComiketLocation(url: sent.url))
            let opened = try await model.showSharedLocation(received)
            XCTAssertTrue(opened, hallID)
            XCTAssertEqual(model.destination?.tableID, table.id, hallID)
            XCTAssertEqual(model.venueLevel, level, hallID)
        }

        let south = try XCTUnwrap(fixture.scenes[Fixture.southMapID])
        let s4 = try XCTUnwrap(fixture.table(in: "hall.s4", of: south))
        let location = try XCTUnwrap(SharedComiketLocation(eventNumber: Fixture.eventNumber, sceneID: south.id, tableID: s4.id, subspace: nil))
        model.select(level: 1)
        let opened = try await model.showSharedLocation(location)
        XCTAssertTrue(opened)
        XCTAssertEqual(model.venueLevel, 4)
    }

    func testASharedLocationOfAnUnknownSpaceIsNotShown() async throws {
        let fixture = try Fixture()
        let model = try fixture.model()
        let location = try XCTUnwrap(
            SharedComiketLocation(
                eventNumber: Fixture.eventNumber, sceneID: .init(day: 1, mapID: Fixture.westMapID),
                tableID: .init(blockID: 9_999, spaceNumber: 1), subspace: nil
            )
        )
        let opened = try await model.showSharedLocation(location)
        XCTAssertFalse(opened)
        XCTAssertNil(model.destination)
        XCTAssertEqual(model.venueLevel, 1)
    }

    /// "Show on Map" from a circle in another hall: the chip names the hall
    /// of the space, and an event or facility callout of the old view
    /// closes (cominavi/cominavi#107 W6.3).
    func testShowOnMapShowsTheHallOfTheSpaceAndClosesTheCallouts() async throws {
        let fixture = try Fixture()
        let model = try fixture.model()
        model.select(mapID: Fixture.westMapID)
        let state = MapScreenState(
            model: model,
            locationService: WhereAmILocationService(),
            onboardingStore: FeatureOnboardingStore(defaults: try fixture.emptyDefaults())
        )
        state.selectedEventFeatureIDs = ["route.east-entry"]
        state.selectedVenueFacilityIDs = ["facility.toilet-w1"]

        let south = try XCTUnwrap(fixture.scenes[Fixture.southMapID])
        let s1 = try XCTUnwrap(fixture.table(in: "hall.s1", of: south))
        let location = try XCTUnwrap(
            SharedComiketLocation(eventNumber: Fixture.eventNumber, sceneID: south.id, tableID: s1.id, subspace: 1)
        )
        let opened = try await state.showSharedLocation(location)
        XCTAssertTrue(opened)
        XCTAssertEqual(model.scope, .venue)
        XCTAssertEqual(model.selectedMapID, Fixture.southMapID)
        XCTAssertEqual(model.destination?.tableID, s1.id)
        XCTAssertEqual(state.selectedEventFeatureIDs, [])
        XCTAssertEqual(state.selectedVenueFacilityIDs, [])
    }

    // MARK: Taps in every hall

    /// At table zoom a tap on a table opens it in every hall, whichever hall
    /// the chip shows, and names that table's hall. A tap between tables
    /// opens nothing, and never fits a hall (cominavi/cominavi#107 W3.1).
    func testATapAtTableZoomOpensATableInEveryHallWhateverTheChipShows() throws {
        let fixture = try Fixture()
        for (mapID, scene) in fixture.scenes.sorted(by: { $0.key < $1.key }) {
            for table in scene.tables where table.id.spaceNumber == 2 && table.id.blockID % 10 == 1 {
                // West 3 and 4 and South 3 and 4 are on 4F, over 1F.
                let level = try XCTUnwrap(fixture.levelResolver.levels(of: table, mapID: mapID)?.min())
                let renderer = try fixture.renderer(showing: Fixture.westMapID == mapID ? 1 : Fixture.westMapID, level: level)
                let campusPoint = try fixture.campusCenter(of: table, mapID: mapID)
                let viewPoint = renderer.centre(onCampus: campusPoint, zoomFactor: 20)
                XCTAssertGreaterThanOrEqual(renderer.scene.zoomFactor, UnifiedBigSightScene.tableHitZoomFactor)
                guard case .table(let hit, _, let hitMapID) = renderer.scene.hit(at: viewPoint, in: renderer.view) else {
                    XCTFail("No table hit for \(table.blockName)\(table.id.spaceNumber) on map \(mapID)")
                    continue
                }
                XCTAssertEqual(hit.id, table.id)
                XCTAssertEqual(hitMapID, mapID)
            }
        }

        // Between two tables of a block: 40 units apart, 40 wide, so the
        // gap is zero; outside the block on its open side instead.
        let renderer = try fixture.renderer(showing: 1)
        let south = try XCTUnwrap(fixture.scenes[Fixture.southMapID])
        let corner = try XCTUnwrap(fixture.table(in: "hall.s1", of: south))
        let transform = try XCTUnwrap(
            fixture.campus.venues.first { $0.id == Fixture.southMapID }?.transform(for: corner.id)
        )
        let outside = CGPoint(x: corner.origin.x - 30, y: corner.origin.y - 30).applying(transform)
        let viewPoint = renderer.centre(onCampus: outside, zoomFactor: 20)
        XCTAssertNil(renderer.scene.hit(at: viewPoint, in: renderer.view))
    }

    /// Below table zoom a tap on another hall fits that hall; on the shown
    /// hall it does nothing.
    func testATapBelowTableZoomFitsAnotherHall() throws {
        let fixture = try Fixture()
        let renderer = try fixture.renderer(showing: 1)
        let east123 = try XCTUnwrap(fixture.scenes[1])
        let east456 = try XCTUnwrap(fixture.scenes[2])
        let e3 = try XCTUnwrap(fixture.table(in: "hall.e3", of: east123))
        let e4 = try XCTUnwrap(fixture.table(in: "hall.e4", of: east456))
        // The camera rests between East 3 and East 4, both on screen.
        let points = [1: try fixture.campusCenter(of: e3, mapID: 1), 2: try fixture.campusCenter(of: e4, mapID: 2)]
        let middle = CGPoint(x: (points[1]!.x + points[2]!.x) / 2, y: (points[1]!.y + points[2]!.y) / 2)
        _ = renderer.centre(onCampus: middle, zoomFactor: 3)
        XCTAssertLessThan(renderer.scene.zoomFactor, UnifiedBigSightScene.tableHitZoomFactor)
        let shownID = try XCTUnwrap(renderer.scene.selectedMapID)
        let otherID = shownID == 1 ? 2 : 1
        let shown = renderer.scene.viewPoint(forCampus: try XCTUnwrap(points[shownID]), in: renderer.view)
        let other = renderer.scene.viewPoint(forCampus: try XCTUnwrap(points[otherID]), in: renderer.view)
        XCTAssertTrue(renderer.view.bounds.contains(shown), "The shown hall is off screen at \(shown)")
        XCTAssertTrue(renderer.view.bounds.contains(other), "The other hall is off screen at \(other)")
        XCTAssertNil(renderer.scene.hit(at: shown, in: renderer.view))
        guard case .venue(let venue) = renderer.scene.hit(at: other, in: renderer.view) else {
            return XCTFail("A tap on another hall below table zoom should fit it")
        }
        XCTAssertEqual(venue.id, otherID)
    }

    /// When the camera comes to rest over a hall, the chip takes that hall
    /// without a camera move (cominavi/cominavi#107 W3.2); an open circle
    /// sheet keeps its hall.
    func testTheChipFollowsTheHallUnderTheCameraAtRest() throws {
        let fixture = try Fixture()
        let renderer = try fixture.renderer(showing: 1)
        var changes: [Int?] = []
        renderer.scene.onSemanticScopeChange = { _, mapID in changes.append(mapID) }

        let south = try XCTUnwrap(fixture.scenes[Fixture.southMapID])
        let s1 = try XCTUnwrap(fixture.table(in: "hall.s1", of: south))
        _ = renderer.centre(onCampus: try fixture.campusCenter(of: s1, mapID: Fixture.southMapID), zoomFactor: 20)
        XCTAssertEqual(changes, [Fixture.southMapID])
        XCTAssertEqual(renderer.scene.selectedMapID, Fixture.southMapID)
        let restingCenter = renderer.scene.cameraCampusCenter

        // The camera stays where the user left it.
        renderer.update(showing: Fixture.southMapID)
        XCTAssertEqual(renderer.scene.cameraCampusCenter.x, restingCenter.x, accuracy: 0.001)
        XCTAssertEqual(renderer.scene.cameraCampusCenter.y, restingCenter.y, accuracy: 0.001)

        // With a circle sheet open, the chip keeps its hall.
        let west = try XCTUnwrap(fixture.scenes[Fixture.westMapID])
        let w1 = try XCTUnwrap(fixture.table(in: "hall.w1", of: west))
        renderer.update(showing: Fixture.southMapID, selectedTableID: s1.id)
        _ = renderer.centre(onCampus: try fixture.campusCenter(of: w1, mapID: Fixture.westMapID), zoomFactor: 20)
        XCTAssertEqual(changes, [Fixture.southMapID])
    }
}

/// A renderer in an `SKView`, moved by the same calls as the gestures.
@MainActor
private struct TestRenderer {
    let scene: UnifiedBigSightScene
    let view: SKView
    let campus: BigSightCampusScene

    func update(showing mapID: Int, level: Int = 1, selectedTableID: CatalogMapTable.ID? = nil) {
        scene.update(
            campus: campus, scope: .venue, venueLevel: level, selectedMapID: mapID, selectedTableID: selectedTableID,
            circlePlacements: [], circleArtwork: [:], searchMatches: [], searchActive: false,
            genrePlacements: [], bookmarks: [], locatedUser: nil
        )
    }

    /// Zooms and pans, as a pinch and a drag do, until the campus point is
    /// in the middle of the view at the zoom factor. Returns its view point.
    func centre(onCampus point: CGPoint, zoomFactor: CGFloat) -> CGPoint {
        let middle = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        scene.beginGesture()
        let start = scene.viewPoint(forCampus: point, in: view)
        scene.pan(by: CGPoint(x: middle.x - start.x, y: middle.y - start.y), in: view)
        scene.zoom(by: zoomFactor / scene.zoomFactor, around: middle, in: view)
        scene.endGesture()
        return scene.viewPoint(forCampus: point, in: view)
    }
}

// MARK: - Fixture

/// A synthetic Comiket with tables in all 16 halls of the bundled base map,
/// on five catalog maps: East 1–3, East 4–6, East 7–8, West 1–4, South 1–4.
@MainActor
private struct Fixture {
    static let eventNumber = 984
    static let westMapID = 4
    static let southMapID = 5
    /// Map units to degrees: 120 units are about 11 m.
    private static let degreesPerUnit = 0.000_001
    private static let maps: [(mapID: Int, name: String, mapName: String, halls: [String])] = [
        (1, "東123", "E123", ["hall.e1", "hall.e2", "hall.e3"]),
        (2, "東456", "E456", ["hall.e4", "hall.e5", "hall.e6"]),
        (3, "東78", "E78", ["hall.e7", "hall.e8"]),
        (westMapID, "西1234", "W1234", ["hall.w1", "hall.w2", "hall.w3", "hall.w4"]),
        (southMapID, "南1234", "S1234", ["hall.s1", "hall.s2", "hall.s3", "hall.s4"]),
    ]

    let footprints = VenueHallFootprints.bundled
    let registration: TableRegistration
    let scenes: [Int: CatalogMapScene]
    let dayHalls: [UFDSchema.DayHall]
    let interiorPoints: [String: CGPoint]
    let venues: [WhereAmIVenueOption]
    let campus: BigSightCampusScene
    private let areaIDByHall: [String: Int]

    init() throws {
        var interiorPoints: [String: CGPoint] = [:]
        var registeredHalls: [TableRegistration.Hall] = []
        var scenes: [Int: CatalogMapScene] = [:]
        var areaIDByHall: [String: Int] = [:]
        var areaID = 1
        for map in Self.maps {
            var tables: [CatalogMapTable] = []
            for hallID in map.halls {
                let hall = try XCTUnwrap(VenueHallFootprints.bundled.halls.first { $0.id == hallID }, hallID)
                let point = try XCTUnwrap(Self.interiorPoint(of: hall), hallID)
                interiorPoints[hallID] = point
                // A 120 × 120 unit block centred on the point, north up.
                let center = BigSightCampusLayout.coordinate(from: point)
                registeredHalls.append(
                    TableRegistration.Hall(
                        area: hallID, areaID: areaID, mapID: map.mapID, baseMapHallID: hallID,
                        transform: try .init([
                            Self.degreesPerUnit, 0, center.longitude - Self.degreesPerUnit * 60,
                            0, -Self.degreesPerUnit, center.latitude + Self.degreesPerUnit * 60,
                        ]),
                        regions: []
                    )
                )
                for index in 0..<9 {
                    tables.append(
                        CatalogMapTable(
                            id: .init(blockID: areaID * 10 + index / 3, spaceNumber: index % 3 + 1),
                            blockName: "\(hallID.last ?? "?")\(index / 3)",
                            origin: CGPoint(x: (index % 3) * 40, y: (index / 3) * 40),
                            orientation: .aLeft,
                            hallID: areaID
                        )
                    )
                }
                areaIDByHall[hallID] = areaID
                areaID += 1
            }
            scenes[map.mapID] = CatalogMapScene(
                id: .init(day: 1, mapID: map.mapID), name: map.name, size: CGSize(width: 120, height: 120),
                tableSize: CGSize(width: 40, height: 40), tables: tables
            )
        }
        registration = TableRegistration(comiketNo: Self.eventNumber, halls: registeredHalls)
        self.scenes = scenes
        self.interiorPoints = interiorPoints
        self.areaIDByHall = areaIDByHall
        dayHalls = Self.maps.map {
            UFDSchema.DayHall(
                id: $0.mapName, name: $0.name, mapName: $0.mapName, externalMapId: $0.mapID,
                externalCorrespondingFloorId: $0.mapID, areas: []
            )
        }
        let campus = try XCTUnwrap(
            BigSightCampusLayout.make(
                day: 1, halls: dayHalls, scenes: scenes,
                registration: registration
            )
        )
        XCTAssertEqual(campus.venues.count, Self.maps.count)
        self.campus = campus
        venues = campus.venues.map { WhereAmIVenueOption(displayName: $0.scene.name, placement: $0) }
    }

    /// The point of a fine grid inside the hall nearest its vertex centroid.
    static func interiorPoint(of hall: VenueHallFootprints.Hall) -> CGPoint? {
        let ring = hall.ring
        guard !ring.isEmpty else { return nil }
        let centroid = CGPoint(
            x: ring.map(\.x).reduce(0, +) / CGFloat(ring.count),
            y: ring.map(\.y).reduce(0, +) / CGFloat(ring.count)
        )
        if hall.contains(centroid) { return centroid }
        let bounds = ring.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
        var best: CGPoint?
        for i in 0..<40 {
            for j in 0..<40 {
                let point = CGPoint(
                    x: bounds.minX + bounds.width * (CGFloat(i) + 0.5) / 40,
                    y: bounds.minY + bounds.height * (CGFloat(j) + 0.5) / 40
                )
                guard hall.contains(point) else { continue }
                if best.map({ hypot($0.x - centroid.x, $0.y - centroid.y) > hypot(point.x - centroid.x, point.y - centroid.y) }) ?? true {
                    best = point
                }
            }
        }
        return best
    }

    /// A point that only `hallID` holds, on any level.
    func pointOnlyIn(_ hallID: String) -> CGPoint? {
        guard let hall = footprints.halls.first(where: { $0.id == hallID }) else { return nil }
        let bounds = hall.ring.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
        for i in 0..<40 {
            for j in 0..<40 {
                let point = CGPoint(
                    x: bounds.minX + bounds.width * (CGFloat(i) + 0.5) / 40,
                    y: bounds.minY + bounds.height * (CGFloat(j) + 0.5) / 40
                )
                if footprints.halls(containing: point).map(\.id) == [hallID] { return point }
            }
        }
        return nil
    }

    static func reading(at point: CGPoint) -> WhereAmILocationReading {
        WhereAmILocationReading(coordinate: BigSightCampusLayout.coordinate(from: point), horizontalAccuracy: 5, timestamp: .now)
    }

    func gpsUser(at point: CGPoint, shownLevel: Int, venues: [WhereAmIVenueOption]? = nil) -> LocatedMapUser? {
        WhereAmIResolver.gpsLocatedUser(
            from: Self.reading(at: point), headingDegrees: nil, venues: venues ?? self.venues,
            shownLevel: shownLevel, halls: footprints
        )
    }

    func hallID(of user: LocatedMapUser) -> String? {
        guard let table = scenes[user.sceneID.mapID]?.tableByID[user.tableID] else { return nil }
        return registration.hall(for: table, mapID: user.sceneID.mapID)?.baseMapHallID
    }

    func levels(of user: LocatedMapUser) -> [Int]? {
        guard let table = scenes[user.sceneID.mapID]?.tableByID[user.tableID] else { return nil }
        return levelResolver.levels(of: table, mapID: user.sceneID.mapID)
    }

    /// Metres between where the map draws the marker and the fix.
    func markerDistance(_ user: LocatedMapUser, from point: CGPoint) throws -> CGFloat {
        let venue = try XCTUnwrap(venues.first { $0.id == user.sceneID.mapID })
        let marker = user.point.applying(try XCTUnwrap(venue.placement.transform(for: user.tableID)))
        return hypot(marker.x - point.x, marker.y - point.y)
    }

    func table(in hallID: String, of scene: CatalogMapScene) -> CatalogMapTable? {
        guard let areaID = areaIDByHall[hallID] else { return nil }
        return scene.tables.first { $0.hallID == areaID }
    }

    var levelResolver: VenueLevelResolver {
        VenueLevelResolver(registration: registration, hallLevels: VenueLevels.bundledHallLevels)
    }

    func emptyDefaults() throws -> UserDefaults {
        let suite = "WhereAmIVectorMapTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    /// The middle of a table in campus metres.
    func campusCenter(of table: CatalogMapTable, mapID: Int) throws -> CGPoint {
        let venue = try XCTUnwrap(campus.venues.first { $0.id == mapID })
        let transform = try XCTUnwrap(venue.transform(for: table.id))
        let size = venue.scene.tableSize
        return CGPoint(x: table.origin.x + size.width / 2, y: table.origin.y + size.height / 2)
            .applying(transform)
    }

    /// A renderer whose chip shows a hall, with no camera move asked.
    func renderer(showing mapID: Int, level: Int = 1) throws -> TestRenderer {
        let scene = UnifiedBigSightScene(campus: campus)
        scene.reduceMotion = true
        let view = SKView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        view.presentScene(scene)
        let renderer = TestRenderer(scene: scene, view: view, campus: campus)
        renderer.update(showing: mapID, level: level)
        return renderer
    }

    func model() throws -> MapScreenModel {
        let suite = "WhereAmIVectorMapTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return MapScreenModel(
            days: [
                UFDSchema.Day(
                    id: "where-am-i-vector-1", dayIndex: 1,
                    date: DateComponents(year: 2026, month: 12, day: 29), halls: dayHalls
                )
            ],
            eventNumber: Self.eventNumber,
            catalog: SceneMapCatalog(scenes: scenes),
            userPlanStore: InMemoryUserPlanStore(),
            levelResolver: levelResolver,
            levelDefaults: defaults,
            tableRegistration: registration
        )
    }
}

/// A catalog of fixed scenes with no circles.
private struct SceneMapCatalog: MapCatalog {
    let scenes: [Int: CatalogMapScene]

    func scene(day: Int, mapID: Int) async throws -> CatalogMapScene {
        guard let scene = scenes[mapID] else { throw MapCatalogError.missingMap(mapID) }
        return scene
    }

    func sceneWithoutArtwork(day: Int, mapID: Int) async throws -> CatalogMapScene {
        try await scene(day: day, mapID: mapID)
    }

    func circles(day: Int, tableID: CatalogMapTable.ID) async throws -> [CatalogMapCircle] { [] }
    func circlePlacements(in viewport: CatalogMapViewport) async throws -> [CatalogMapCirclePlacement] { [] }
    func circleImages(circleIDs: [Int]) async throws -> [Int: Data] { [:] }
    func search(day: Int, query: String) async throws -> [CatalogMapSearchMatch] { [] }
    func genrePlacements(day: Int, mapID: Int) async throws -> [CatalogMapGenrePlacement] { [] }
    func bookmarkLocations(updateIDs: [Int]) async throws -> [CatalogBookmarkLocation] { [] }
    func bookmarkLocations(publicCircleIDs: [Int]) async throws -> [CatalogBookmarkLocation] { [] }
}
