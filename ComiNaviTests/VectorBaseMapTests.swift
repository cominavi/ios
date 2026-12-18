import MapLibre
import StoreKit
import XCTest

@testable import ComiNavi

final class VectorBaseMapTests: XCTestCase {
    // MARK: Test Build tools

    /// The Test Build section (the event layer preview) stays a test tool: it
    /// shows only in a build with the tools that TestFlight or Xcode
    /// installed. App Review runs in the sandbox, which StoreKit reports as
    /// TestFlight, so a build without the tools must not show it there.
    func testTheEventLayerPreviewNeedsTheToolsAndTestFlight() {
        let expected: [AppDistributionChannel?: Bool] = [.testFlight: true, .xcode: true, .appStore: false, nil: false]
        for tools in [true, false] {
            for (distribution, isOn) in expected {
                XCTAssertEqual(
                    TestBuildTools.isAvailable(in: .testFlight, distribution: distribution, testBuildTools: tools),
                    isOn && tools,
                    "tools \(tools) \(String(describing: distribution))"
                )
            }
        }
        for build in [AppBuildEnvironment.debug, .staging] {
            XCTAssertTrue(TestBuildTools.isAvailable(in: build, distribution: nil, testBuildTools: false))
        }
    }

    /// A build without the tools forgets the event layer choices that a
    /// TestFlight build with them stored, even where StoreKit says
    /// TestFlight.
    func testABuildWithoutTheToolsForgetsTheEventLayerChoices() throws {
        let defaults = try makeDefaults()
        defaults.set(2, forKey: EventLayerComiket.previewRequestKey)
        Self.launch(.testFlight, .testFlight, true, defaults)
        XCTAssertEqual(defaults.integer(forKey: EventLayerComiket.defaultsKey), EventLayerComiket.previewComiket)

        Self.launch(.testFlight, .testFlight, false, defaults)
        for key in [EventLayerComiket.previewRequestKey, EventLayerComiket.defaultsKey, EventLayerComiket.dayDefaultsKey] {
            XCTAssertNil(defaults.object(forKey: key), key)
        }
    }

    /// The unit tests run the Debug build, which never sets the condition.
    func testTheDebugBuildDoesNotCompileInTheTools() {
        XCTAssertFalse(TestBuildTools.isCompiledIn)
    }

    /// Over the preview Comiket's own catalog, the catalog's day picker
    /// decides, whatever day the Test Build section stored.
    func testTheTestBuildDayDoesNotOverrideThePreviewComiketsOwnCatalog() throws {
        let defaults = try makeDefaults()
        defaults.set(2, forKey: EventLayerComiket.previewRequestKey)
        Self.launch(.debug, nil, false, defaults)
        let preview = EventLayerComiket.previewComiket
        XCTAssertEqual(EventLayerComiket.number(forCatalog: preview, build: .debug, defaults: defaults), preview)
        XCTAssertEqual(EventLayerComiket.day(forCatalogDay: 1, catalogComiket: preview, build: .debug, defaults: defaults), 1)
        XCTAssertEqual(EventLayerComiket.day(forCatalogDay: 1, catalogComiket: 108, build: .debug, defaults: defaults), 2)
    }

    /// A choice in the Test Build section applies at once, without a launch.
    @MainActor
    func testAnEventLayerPreviewChoiceAppliesAtOnce() throws {
        let defaults = try makeDefaults()
        let preview = EventLayerPreview()
        let store = EventLayerStore(
            fetcher: EventLayerFetcher(
                origin: try XCTUnwrap(URL(string: "https://cominavi.test")),
                transport: { _ in throw URLError(.notConnectedToInternet) }
            ),
            files: EventLayerFiles(cacheDirectory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), bundle: .main)
        )
        preview.choose(day: 3, defaults: defaults, store: store)
        XCTAssertEqual(preview.revision, 1)
        XCTAssertEqual(EventLayerComiket.number(forCatalog: 108, build: .debug, defaults: defaults), EventLayerComiket.previewComiket)
        XCTAssertEqual(EventLayerComiket.day(forCatalogDay: 1, catalogComiket: 108, build: .debug, defaults: defaults), 3)

        preview.choose(day: 0, defaults: defaults, store: store)
        XCTAssertEqual(EventLayerComiket.number(forCatalog: 108, build: .debug, defaults: defaults), 108)
        XCTAssertEqual(EventLayerComiket.day(forCatalogDay: 1, catalogComiket: 108, build: .debug, defaults: defaults), 1)
    }

    /// The Test Build section's event layer day takes effect at launch: the
    /// preview Comiket's layer on the chosen day over the open catalog, and
    /// Off returns to the catalog's own layer and day.
    func testEventLayerPreviewRequestTakesEffectAtLaunch() throws {
        let defaults = try makeDefaults()
        XCTAssertEqual(EventLayerComiket.number(forCatalog: 108, build: .debug, defaults: defaults), 108)
        XCTAssertEqual(EventLayerComiket.day(forCatalogDay: 2, catalogComiket: 108, build: .debug, defaults: defaults), 2)

        defaults.set(3, forKey: EventLayerComiket.previewRequestKey)
        XCTAssertEqual(EventLayerComiket.day(forCatalogDay: 2, catalogComiket: 108, build: .debug, defaults: defaults), 2, "not before launch")
        Self.launch(.debug, nil, false, defaults)
        XCTAssertEqual(EventLayerComiket.number(forCatalog: 108, build: .debug, defaults: defaults), 109)
        XCTAssertEqual(EventLayerComiket.day(forCatalogDay: 2, catalogComiket: 108, build: .debug, defaults: defaults), 3)
        // A TestFlight build whose channel is unknown at launch (as in this
        // test host) ignores the override, like an App Store install.
        XCTAssertEqual(EventLayerComiket.number(forCatalog: 108, build: .testFlight, defaults: defaults), 108)
        XCTAssertEqual(EventLayerComiket.day(forCatalogDay: 2, catalogComiket: 108, build: .testFlight, defaults: defaults), 2)

        defaults.set(0, forKey: EventLayerComiket.previewRequestKey)
        Self.launch(.debug, nil, false, defaults)
        XCTAssertEqual(EventLayerComiket.number(forCatalog: 108, build: .debug, defaults: defaults), 108)
        XCTAssertEqual(EventLayerComiket.day(forCatalogDay: 2, catalogComiket: 108, build: .debug, defaults: defaults), 2)

        defaults.set(1, forKey: EventLayerComiket.previewRequestKey)
        Self.launch(.testFlight, .testFlight, true, defaults)
        Self.launch(.testFlight, .appStore, false, defaults)
        for key in [EventLayerComiket.previewRequestKey, EventLayerComiket.defaultsKey, EventLayerComiket.dayDefaultsKey] {
            XCTAssertNil(defaults.object(forKey: key), key)
        }
    }

    /// What `ComiNaviApp` does at launch.
    private static func launch(
        _ build: AppBuildEnvironment, _ distribution: AppDistributionChannel?, _ tools: Bool, _ defaults: UserDefaults
    ) {
        TestBuildTools.applyRequests(build: build, distribution: distribution, defaults: defaults, testBuildTools: tools)
    }

    /// The remembered channel belongs to one installation: an App Store
    /// install over a TestFlight one does not read TestFlight's answer.
    func testRememberedDistributionBelongsToOneInstallation() throws {
        let defaults = try makeDefaults()
        XCTAssertNil(AppDistribution.channel(defaults: defaults, installation: "A"))
        AppDistribution.remember(.testFlight, defaults: defaults, installation: "A")
        XCTAssertEqual(AppDistribution.channel(defaults: defaults, installation: "A"), .testFlight)
        XCTAssertNil(AppDistribution.channel(defaults: defaults, installation: "B"))
        AppDistribution.remember(nil, defaults: defaults, installation: "A")
        XCTAssertNil(AppDistribution.channel(defaults: defaults, installation: "A"))
    }

    func testStoreKitEnvironmentsMapToChannels() {
        XCTAssertEqual(AppDistributionChannel(.production), .appStore)
        XCTAssertEqual(AppDistributionChannel(.sandbox), .testFlight)
        XCTAssertEqual(AppDistributionChannel(.xcode), .xcode)
    }

    // MARK: Base map and labels

    func testBundledBaseMapLoadsWithASite() throws {
        let baseMap = try VenueBaseMap.load()
        let features = try XCTUnwrap(baseMap["features"] as? [[String: Any]])
        XCTAssertFalse(features.isEmpty)
        let site = try XCTUnwrap(VenueBaseMap.siteGeometry(in: baseMap))
        XCTAssertEqual(site["type"] as? String, "Polygon")
    }

    /// The site covers the ground north of the Conference Tower, so the
    /// street map's garden, footpaths and offset walkway outline do not show
    /// through a notch (cominavi/cominavi#104 W4.4, W4.5). The road beyond
    /// the sidewalk stays outside.
    func testTheSiteCoversTheGroundNorthOfTheConferenceTower() throws {
        let site = try XCTUnwrap(VenueBaseMap.siteGeometry(in: try VenueBaseMap.load()))
        let rings = try XCTUnwrap(site["coordinates"] as? [[[Double]]])
        for (name, point) in [
            ("garden", [139.79454, 35.63098]),
            ("OpenStreetMap walkway outline", [139.79490, 35.63090]),
            ("ground by Yagura Bridge", [139.79370, 35.63105]),
        ] {
            XCTAssertTrue(EventLayerFeatures.polygon(rings, contains: point), name)
        }
        XCTAssertFalse(EventLayerFeatures.polygon(rings, contains: [139.79400, 35.63165]), "豊洲有明線")
    }

    /// The East halls' aprons are neutral 1F paths that join the street
    /// paths, so the map shows that the ground around the halls can be walked
    /// (cominavi/cominavi#104 W5.7).
    func testTheEastHallsApronsArePathsOnTheFirstFloor() throws {
        let features = try XCTUnwrap(try VenueBaseMap.load()["features"] as? [[String: Any]])
        func properties(_ id: String) throws -> [String: Any] {
            let feature = try XCTUnwrap(features.first { ($0["properties"] as? [String: Any])?["id"] as? String == id }, id)
            return try XCTUnwrap(feature["properties"] as? [String: Any])
        }
        for id in ["walkway.path-east-apron-north", "walkway.path-east-apron-west"] {
            let path = try properties(id)
            XCTAssertEqual(path["kind"] as? String, "path", id)
            XCTAssertEqual(path["levels"] as? [Int], [1], id)
            XCTAssertNil(path["closed"], id)
        }
    }

    /// cominavi/cominavi#104 W5.7: neutral paths run around E4-E6, E7 and E8,
    /// along the East parking lot (the East waiting lines) and to the C109
    /// East entrance, and they join the paths that come from the street.
    func testThePathsAroundTheEastHallsReachTheEastEntrance() throws {
        let features = try XCTUnwrap(try VenueBaseMap.load()["features"] as? [[String: Any]])
        var paths: [String: [[Double]]] = [:]
        for feature in features {
            guard let properties = feature["properties"] as? [String: Any],
                  properties["kind"] as? String == "path",
                  let id = properties["id"] as? String,
                  let geometry = feature["geometry"] as? [String: Any],
                  let coordinates = geometry["coordinates"] as? [[Double]] else { continue }
            paths[id] = coordinates
        }
        let east = ["walkway.path-east-ring-e7-e8", "walkway.path-east-ring-north", "walkway.path-east-e7-north",
                    "walkway.path-east-parking-west", "walkway.path-east-entrance"]
        for id in east {
            XCTAssertNotNil(paths[id], id)
        }

        // Every East path is reached from the street paths through shared vertices.
        func key(_ point: [Double]) -> String { "\(point[0]),\(point[1])" }
        var reached: Set<String> = []
        var pending = paths.filter { !$0.key.hasPrefix("walkway.path-east-") }.keys.map { $0 }
        var joined = Set(pending)
        while let id = pending.popLast() {
            reached.formUnion(paths[id, default: []].map(key))
            for (other, points) in paths where !joined.contains(other) && points.contains(where: { reached.contains(key($0)) }) {
                joined.insert(other)
                pending.append(other)
            }
        }
        for id in east {
            XCTAssertTrue(joined.contains(id), "\(id) is not joined to the street paths")
        }

        // The point of entrance.east in the C109 event layer.
        let entrance = [139.80080, 35.63480]
        let end = try XCTUnwrap(paths["walkway.path-east-entrance"]?.last)
        let metresPerDegree = 111_320.0
        let dx = (end[0] - entrance[0]) * metresPerDegree * cos(entrance[1] * .pi / 180)
        let dy = (end[1] - entrance[1]) * metresPerDegree
        XCTAssertLessThan((dx * dx + dy * dy).squareRoot(), 5)
    }

    func testMalformedBaseMapIsRejected() {
        XCTAssertThrowsError(try VenueBaseMap.load(from: Data(#"{"type": "Feature"}"#.utf8))) { error in
            XCTAssertEqual(error as? VenueBaseMap.LoadError, .notAFeatureCollection)
        }
    }

    func testDisplayLanguageFollowsTheAppLocalization() {
        XCTAssertEqual(VenueBaseMap.displayLanguage(preferredLocalizations: ["ja"]), "ja")
        XCTAssertEqual(VenueBaseMap.displayLanguage(preferredLocalizations: ["en-GB"]), "en")
        XCTAssertEqual(VenueBaseMap.displayLanguage(preferredLocalizations: ["ko"]), "ko")
        XCTAssertEqual(VenueBaseMap.displayLanguage(preferredLocalizations: ["zh-Hans"]), "zh-Hans")
        XCTAssertEqual(VenueBaseMap.displayLanguage(preferredLocalizations: ["zh-Hant"]), "zh-Hant")
        XCTAssertEqual(VenueBaseMap.displayLanguage(preferredLocalizations: ["zh_TW"]), "zh-Hant")
        XCTAssertEqual(VenueBaseMap.displayLanguage(preferredLocalizations: ["fr", "ja"]), "ja")
        XCTAssertEqual(VenueBaseMap.displayLanguage(preferredLocalizations: ["fr"]), "en")
    }

    func testLabelFallsBackToEnglishThenJapanese() {
        let full: [String: Any] = ["ja": "西3ホール", "en": "West Hall 3", "ko": "서3홀"]
        XCTAssertEqual(VenueBaseMap.label(for: full, language: "ko"), "서3홀")
        XCTAssertEqual(VenueBaseMap.label(for: full, language: "zh-Hans"), "West Hall 3")
        XCTAssertEqual(VenueBaseMap.label(for: ["ja": "西3ホール"], language: "ko"), "西3ホール")
        XCTAssertEqual(VenueBaseMap.label(for: ["ja": "西3ホール", "en": ""], language: "en"), "西3ホール")
        XCTAssertNil(VenueBaseMap.label(for: [:], language: "en"))
    }

    func testEveryNamedFeatureGetsAFlatLabel() throws {
        let baseMap = try VenueBaseMap.load()
        let labelled = VenueBaseMap.withLabels(baseMap, language: "ja")
        let features = try XCTUnwrap(labelled["features"] as? [[String: Any]])
        var labelPoints = 0
        for feature in features {
            let properties = try XCTUnwrap(feature["properties"] as? [String: Any])
            guard let name = properties["name"] as? [String: Any] else {
                XCTAssertNil(properties["label"])
                continue
            }
            XCTAssertEqual(properties["label"] as? String, (name["ja"] as? String).map(VenueBaseMap.mapLabel))
            if properties["class"] as? String == "label" { labelPoints += 1 }
        }
        XCTAssertGreaterThan(labelPoints, 0)
        let english = VenueBaseMap.withLabels(baseMap, language: "en")
        let hall = try XCTUnwrap((english["features"] as? [[String: Any]])?.first {
            ($0["properties"] as? [String: Any])?["id"] as? String == "label.hall-e1"
        })
        XCTAssertEqual((hall["properties"] as? [String: Any])?["label"] as? String, "East Hall 1")
    }

    /// In ko, zh-Hans and zh-Hant the map and the place callout showed the
    /// English names (cominavi/cominavi#110): every name has all five.
    func testEveryBaseMapNameIsInEveryAppLanguage() throws {
        let features = try XCTUnwrap(try VenueBaseMap.load()["features"] as? [[String: Any]])
        var named = 0
        for feature in features {
            guard let properties = feature["properties"] as? [String: Any],
                let name = properties["name"] as? [String: String]
            else { continue }
            named += 1
            for language in VenueBaseMap.languages {
                XCTAssertFalse((name[language] ?? "").isEmpty, "\(properties["id"] ?? "?") has no \(language) name")
            }
        }
        XCTAssertGreaterThan(named, 100)
        let hall = try XCTUnwrap(VenueBaseMap.withLabels(try VenueBaseMap.load(), language: "zh-Hant")["features"] as? [[String: Any]])
            .first { ($0["properties"] as? [String: Any])?["id"] as? String == "label.hall-e1" }
        XCTAssertEqual((hall?["properties"] as? [String: Any])?["label"] as? String, "東1館")
    }

    // MARK: Filters

    func testFiltersMatchTheGeneratorForTheCommittedStyles() throws {
        for name in ["VenueLight", "VenueDark"] {
            let style = try VectorVenueStyle.loadStyle(named: name, bundle: .main)
            for layer in try XCTUnwrap(style["layers"] as? [[String: Any]]) {
                let metadata = try XCTUnwrap(layer["metadata"] as? [String: Any])
                // The committed files hold the filter for level 1, no day.
                XCTAssertEqual(
                    json(VenueStyleFilter.filter(metadata: metadata, level: 1)),
                    json(try XCTUnwrap(layer["filter"])),
                    "\(name) \(layer["id"] ?? "")"
                )
            }
        }
    }

    func testLevelFilterShowsTheLevelOrTheOtherLevels() {
        let hall: [String: Any] = ["cominavi:filter": ["==", ["get", "class"], "hall"], "cominavi:level": "on"]
        XCTAssertEqual(
            json(VenueStyleFilter.filter(metadata: hall, level: 4)),
            json(["all", ["==", ["get", "class"], "hall"], ["in", 4, ["get", "levels"]]])
        )
        var other = hall
        other["cominavi:level"] = "off"
        XCTAssertEqual(
            json(VenueStyleFilter.filter(metadata: other, level: 2)),
            json(["all", ["==", ["get", "class"], "hall"], ["!", ["in", 2, ["get", "levels"]]]])
        )
    }

    func testEventLayersTakeTheDayAndTimeWindow() {
        let area: [String: Any] = [
            "cominavi:filter": ["==", ["get", "class"], "area"], "cominavi:level": "on", "cominavi:day": true,
        ]
        // The same case as `test_filter_for_a_day_and_time` in Tools/MapPreview/tests.
        XCTAssertEqual(
            json(VenueStyleFilter.filter(metadata: area, level: 2, day: 1, time: "12:30")),
            json([
                "all",
                ["==", ["get", "class"], "area"],
                ["in", 2, ["get", "levels"]],
                ["in", 1, ["get", "days"]],
                ["any", ["!", ["has", "from"]], ["<=", ["get", "from"], "12:30"]],
                ["any", ["!", ["has", "until"]], [">", ["get", "until"], "12:30"]],
            ])
        )
        // Outside an event day every day draws; base map layers never take a day.
        XCTAssertEqual(VenueStyleFilter.filter(metadata: area, level: 1).count, 3)
        let hall: [String: Any] = ["cominavi:filter": true, "cominavi:level": "on"]
        XCTAssertEqual(VenueStyleFilter.filter(metadata: hall, level: 1, day: 2, time: "10:00").count, 3)
    }

    /// The same case as `test_partition_layers_take_the_open_or_the_closed_ones`
    /// in Tools/MapPreview/tests.
    func testPartitionLayersTakeTheOpenOrTheClosedOnes() {
        let isOpen: [Any] = ["in", ["get", "id"], ["literal", ["partition.a", "partition.b"]]]
        for (side, expected) in [("open", isOpen), ("closed", ["!", isOpen])] {
            let metadata: [String: Any] = ["cominavi:filter": true, "cominavi:partition": side]
            let filter = VenueStyleFilter.filter(
                metadata: metadata, level: 1, openPartitions: ["partition.b", "partition.a"])
            XCTAssertEqual(json(filter.last as Any), json(expected), side)
        }
        let other: [String: Any] = [
            "cominavi:filter": true, "cominavi:level": "off", "cominavi:partition": "closed",
        ]
        XCTAssertEqual(
            json(VenueStyleFilter.filter(metadata: other, level: 4).last as Any),
            json(["!", ["in", 4, ["get", "coveredOn"]]]))
    }

    /// Every partition a bundled Comiket opens is in the base map, so it
    /// leaves the wall layer.
    func testOpenPartitionsAreInTheBaseMap() throws {
        let features = try XCTUnwrap(VenueBaseMap.load()["features"] as? [[String: Any]])
        let partitions = Set(features.compactMap { feature -> String? in
            let properties = feature["properties"] as? [String: Any]
            return properties?["class"] as? String == "partition" ? properties?["id"] as? String : nil
        })
        for comiketNo in [104, 108, 109] {
            let open = try XCTUnwrap(TableRegistration.bundled(comiketNo: comiketNo)).openPartitions
            XCTAssertTrue(open.isSubset(of: partitions), "C\(comiketNo)")
            XCTAssertTrue(open.contains("partition.e1-e2"), "C\(comiketNo)")
        }
        // Cosplay in South 1 and changing rooms in South 2.
        XCTAssertFalse(try XCTUnwrap(TableRegistration.bundled(comiketNo: 104)).openPartitions.contains("partition.s1-s2"))
        XCTAssertTrue(try XCTUnwrap(TableRegistration.bundled(comiketNo: 109)).openPartitions.contains("partition.s1-s2"))
    }

    func testFiltersSurviveTheMapLibrePredicateRoundTrip() throws {
        let venue = try VectorVenueStyle.loadStyle(named: "VenueLight", bundle: .main)
        for level in VenueStyleFilter.levels {
            let all = [Set<String>(), ["partition.e1-e2", "partition.s1-s2"]].flatMap {
                VectorVenueStyle.filters(venue: venue, level: level, day: 2, openPartitions: $0)
            }
            for (id, filter) in all {
                let predicate = NSPredicate(mglJSONObject: filter)
                let back = try XCTUnwrap(predicate.mgl_jsonExpressionObject as? [Any], id)
                XCTAssertTrue(json(back).contains("\"levels\""), "\(id): \(json(back))")
                XCTAssertTrue(json(back).contains("\(level)"), "\(id): \(json(back))")
            }
        }
    }

    // MARK: Composition

    func testComposedStyleDrawsTheVenueOverAStreetMapWithoutLabels() throws {
        let style = try composed(level: 4)
        let layers = try XCTUnwrap(style["layers"] as? [[String: Any]])
        let ids = layers.compactMap { $0["id"] as? String }
        let firstVenue = try XCTUnwrap(ids.firstIndex { $0.hasPrefix(VectorVenueStyle.venueLayerPrefix) })
        // Venue layers are on top of every street layer, site fill first.
        XCTAssertEqual(ids[firstVenue], "venue-site-fill")
        XCTAssertTrue(ids[firstVenue...].allSatisfy { $0.hasPrefix(VectorVenueStyle.venueLayerPrefix) })
        XCTAssertFalse(ids[..<firstVenue].contains { $0.hasPrefix(VectorVenueStyle.venueLayerPrefix) })

        // The street map draws no labels, icons or shields.
        XCTAssertFalse(layers[..<firstVenue].contains { $0["type"] as? String == "symbol" })
        // A street layer costs time in every frame, also where the site fill
        // hides it. Add to a layer's `match` before adding a layer.
        XCTAssertLessThanOrEqual(firstVenue, 14)

        let fill = layers[firstVenue]
        XCTAssertEqual(json(try XCTUnwrap(fill["filter"])), json(["all", ["==", ["get", "class"], "site"], ["in", 4, ["get", "levels"]]]))
    }

    func testComposedStyleCarriesTheLabelledBaseMap() throws {
        let style = try composed(level: 1)
        let sources = try XCTUnwrap(style["sources"] as? [String: Any])
        for id in ["venue-base", "venue-event", "venue-tables", "venue-space-numbers", "venue-block-labels", "venue-hall-use", "openmaptiles"] {
            XCTAssertNotNil(sources[id], id)
        }
        let base = try XCTUnwrap(sources[VectorVenueStyle.baseSourceID] as? [String: Any])
        let data = try XCTUnwrap(base["data"] as? [String: Any])
        let features = try XCTUnwrap(data["features"] as? [[String: Any]])
        XCTAssertTrue(features.contains { ($0["properties"] as? [String: Any])?["label"] as? String == "East Hall 1" })
    }

    /// A label with a kana or kanji draws its digits from the PBF glyphs
    /// moved down to the local glyphs' baseline. A label without one keeps
    /// its font. Every label keeps its offset, so no collision box moves.
    func testEveryVenueLabelPicksTheLocalCJKBaselineByItsText() throws {
        let venue = try VectorVenueStyle.loadStyle(named: "VenueLight", bundle: .main)
        let original = Dictionary(
            uniqueKeysWithValues: VectorVenueStyle.withRuntimeLayers(try XCTUnwrap(venue["layers"] as? [[String: Any]]))
                .compactMap { layer in (layer["id"] as? String).map { ($0, layer) } })
        let layers = try XCTUnwrap(composed(level: 1)["layers"] as? [[String: Any]])
        func flag(_ key: String) -> [Any] { ["==", ["get", key + LocalCJKBaseline.flagSuffix], true] }
        let labels: [String: (condition: [Any], font: String)] = [
            "venue-hall-label": (flag("label"), "Americana-Bold"),
            "venue-hall-name-detail": (flag("label"), "Americana-Bold"),
            "venue-hall-other-level-label": (flag("label"), "Americana-Regular"),
            "venue-block-label": (flag("label"), "Americana-Bold"),
            "venue-facility-label": (["any", flag("groupLabel"), flag("label")], "Americana-Regular"),
            "venue-station-label": (flag("label"), "Americana-Bold"),
            // The tickets under an entrance name are a section of its text.
            "venue-event-entrance-label": (
                ["any", flag("label"), flag(EventLayerFeatures.ticketTextProperty)], "Americana-Bold"
            ),
            // Hall codes and table numbers are Latin, so they keep the
            // Americana stack feature by feature.
            "venue-hall-code": (flag("label"), "Americana-Bold"),
            "venue-space-number": (flag("label"), "Americana-Bold"),
            VectorVenueStyle.closedLabelLayerID: (
                ["any", flag(EventLayerFeatures.closedTextProperty), flag("label")], "Americana-Bold"
            ),
            VectorVenueStyle.hallUseLabelLayerID: (flag("label"), "Americana-Bold"),
            VectorVenueStyle.routeLinkLayerID: (flag("label"), "Americana-Bold"),
            "venue-event-route-label": (flag(EventLayerFeatures.shortLabelProperty), "Americana-Bold"),
            "venue-event-area-label": (flag(EventLayerFeatures.shortLabelProperty), "Americana-Bold"),
            VectorVenueStyle.verticalDestinationLayerID: (flag(VenueLevels.destinationProperty(level: 1)), "Americana-Bold"),
        ]
        for (id, label) in labels {
            let layout = try XCTUnwrap(layers.first { $0["id"] as? String == id }?["layout"] as? [String: Any], id)
            let font: [Any] = [
                "case", label.condition,
                ["literal", [label.font + LocalCJKBaseline.fontStackSuffix]], ["literal", [label.font]],
            ]
            XCTAssertEqual(json(layout["text-font"] ?? NSNull()), json(font), id)
        }
        // The blockers draw a fixed Latin letter and keep their font. (The
        // route arrows lose their text for an icon.)
        for id in ["venue-table-blocker", "venue-station-blocker"] {
            let layout = try XCTUnwrap(layers.first { $0["id"] as? String == id }?["layout"] as? [String: Any], id)
            let before = try XCTUnwrap(original[id]?["layout"] as? [String: Any], id)
            XCTAssertEqual(json(layout["text-font"] ?? NSNull()), json(before["text-font"] ?? NSNull()), id)
            XCTAssertEqual(json(layout["text-offset"] ?? NSNull()), json(before["text-offset"] ?? NSNull()), id)
        }
        // Every venue label with a font is one of the two kinds, and keeps
        // its offset.
        for layer in layers {
            guard let id = layer["id"] as? String, original[id] != nil,
                let layout = layer["layout"] as? [String: Any], let font = layout["text-font"]
            else { continue }
            let before = original[id]?["layout"] as? [String: Any]
            XCTAssertEqual(json(layout["text-offset"] ?? NSNull()), json(before?["text-offset"] ?? NSNull()), id)
            let reads = LocalCJKBaseline.textReads(layout["text-field"] ?? "")
            if reads.properties.isEmpty {
                XCTAssertEqual(json(font), json(before?["text-font"] ?? NSNull()), id)
            } else {
                XCTAssertEqual((font as? [Any])?.first as? String, "case", id)
            }
        }
    }

    func testOnlyTextWithLocalGlyphsIsFlagged() throws {
        XCTAssertTrue(LocalCJKBaseline.hasLocalGlyph("東4ホール"))
        XCTAssertTrue(LocalCJKBaseline.hasLocalGlyph("ひ"))
        XCTAssertTrue(LocalCJKBaseline.hasLocalGlyph("한"))
        // MapLibre 7.1 draws CJK punctuation and the full-width forms with
        // the device's font too.
        for character in ["（", "）", "〜", "、", "。", "・", "～", "㎡"] {
            XCTAssertTrue(LocalCJKBaseline.hasLocalGlyph(character), character)
        }
        XCTAssertFalse(LocalCJKBaseline.hasLocalGlyph("–—·•"))
        XCTAssertFalse(LocalCJKBaseline.hasLocalGlyph("East Hall 4"))
        let collection: [String: Any] = [
            "type": "FeatureCollection",
            "features": [
                ["type": "Feature", "properties": ["label": "東4ホール", "closedText": "閉鎖中", "id": "a"]],
                ["type": "Feature", "properties": ["label": "E4", "closedText": "Closed", "size": 3]],
            ],
        ]
        for data in [EventLayerFeatures.data(collection), VenueTableFeatures.data(collection)] {
            let decoded = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let features = try XCTUnwrap(decoded["features"] as? [[String: Any]])
            let japanese = try XCTUnwrap(features[0]["properties"] as? [String: Any])
            let latin = try XCTUnwrap(features[1]["properties"] as? [String: Any])
            XCTAssertEqual(japanese["label@localCJK"] as? Bool, true)
            XCTAssertEqual(japanese["closedText@localCJK"] as? Bool, true)
            XCTAssertNil(japanese["id@localCJK"])
            XCTAssertEqual(Set(latin.keys), ["label", "closedText", "size"])
        }
    }

    /// MapLibre 7.1 draws 〜、。 with the device's font, so the map gets the
    /// official text, and a label whose only CJK character is 〜 moves its
    /// digits onto the local baseline too.
    func testTheMapKeepsTheWaveDashAndTheIdeographicPunctuation() throws {
        let collection: [String: Any] = [
            "type": "FeatureCollection",
            "features": [
                ["type": "Feature", "properties": ["label": "QRチケット引換所（当日 8:00〜12:30）", "id": "area.qr"]],
                ["type": "Feature", "properties": ["label": "10:30〜", "id": "b"]],
                ["type": "Feature", "properties": ["label": "10:30", "id": "c"]],
            ],
        ]
        for data in [EventLayerFeatures.data(collection), VenueTableFeatures.data(collection)] {
            let decoded = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let features = try XCTUnwrap(decoded["features"] as? [[String: Any]])
            let properties = try features.map { try XCTUnwrap($0["properties"] as? [String: Any]) }
            XCTAssertEqual(properties[0]["label"] as? String, "QRチケット引換所（当日 8:00〜12:30）")
            XCTAssertEqual(properties[0]["label@localCJK"] as? Bool, true)
            XCTAssertEqual(properties[1]["label"] as? String, "10:30〜")
            XCTAssertEqual(properties[1]["label@localCJK"] as? Bool, true)
            XCTAssertNil(properties[2]["label@localCJK"])
        }
    }

    /// A floor change sets the "to 2F" text and its font together. A style
    /// composed on 4F and then moved to 1F tests the 1F property's flag, as
    /// a style composed on 1F does.
    func testTheVerticalDestinationFontFollowsTheFloor() throws {
        for level in VenueStyleFilter.levels {
            let layers = try XCTUnwrap(composed(level: level)["layers"] as? [[String: Any]])
            let layout = try XCTUnwrap(
                layers.first { $0["id"] as? String == VectorVenueStyle.verticalDestinationLayerID }?["layout"]
                    as? [String: Any])
            XCTAssertEqual(json(layout["text-font"] ?? NSNull()), json(VectorVenueStyle.verticalDestinationFont(level: level)))
            XCTAssertEqual(json(layout["text-field"] ?? NSNull()), json(VectorVenueStyle.verticalDestinationText(level: level)))
        }
        let onFirst = json(VectorVenueStyle.verticalDestinationFont(level: 1))
        XCTAssertTrue(onFirst.contains("toLevel1@localCJK"), onFirst)
        XCTAssertFalse(onFirst.contains("toLevel4"), onFirst)
        XCTAssertNotEqual(onFirst, json(VectorVenueStyle.verticalDestinationFont(level: 4)))
    }

    /// The live floor change on a map whose style loaded on 4F installs the
    /// 1F "to 2F" text and font of `venue-vertical`.
    @MainActor
    func testAFloorChangeInstallsTheDestinationFontOfTheNewFloor() throws {
        let json = try VectorVenueStyle.styleJSON(for: .light, level: 4, language: "ja")
        // MapLibre parses an inline style while it creates the view.
        let mapView = MLNMapView(frame: CGRect(x: 0, y: 0, width: 200, height: 200), styleJSON: json)
        let style = try XCTUnwrap(mapView.style)
        func installed() throws -> String {
            let layer = try XCTUnwrap(
                style.layer(withIdentifier: VectorVenueStyle.verticalDestinationLayerID) as? MLNSymbolStyleLayer)
            return self.json(try XCTUnwrap(layer.textFontNames?.mgl_jsonExpressionObject))
        }
        XCTAssertTrue(try installed().contains("toLevel4@localCJK"))
        VectorVenueStyle.apply(level: 1, to: style)
        let font = try installed()
        XCTAssertTrue(font.contains("toLevel1@localCJK"), font)
        XCTAssertFalse(font.contains("toLevel4"), font)
    }

    /// A long name drops its parenthetical on the map, so the map does not
    /// wrap it inside a word (cominavi/cominavi#104 review of W1.5).
    func testALongMapLabelDropsItsParenthetical() {
        XCTAssertEqual(VenueBaseMap.mapLabel("救護室（会議棟1階）"), "救護室")
        XCTAssertEqual(VenueBaseMap.mapLabel("First aid room (Conference Tower 1F)"), "First aid room")
        XCTAssertEqual(VenueBaseMap.mapLabel("喫煙所（屋上）"), "喫煙所（屋上）")
        XCTAssertEqual(VenueBaseMap.mapLabel("（会議棟1階）の救護室です"), "（会議棟1階）の救護室です")
        XCTAssertEqual(VenueBaseMap.mapLabel("エントランスホール"), "エントランスホール")
        XCTAssertEqual(VenueBaseMap.mapLabel("スターバックス コーヒー"), "スターバックス\nコーヒー")
        XCTAssertEqual(VenueBaseMap.mapLabel("うどんとおむすび 大吉"), "うどんとおむすび\n大吉")
        XCTAssertEqual(VenueBaseMap.mapLabel("日比谷 松本楼"), "日比谷 松本楼")
        XCTAssertEqual(VenueBaseMap.mapLabel("Starbucks Coffee"), "Starbucks Coffee")
        // MapLibre breaks after a hyphen: the station's name stays whole.
        XCTAssertEqual(VenueBaseMap.mapLabel("Kokusai-tenjijo Station"), "Kokusai\u{2011}tenjijo Station")
        XCTAssertEqual(VenueBaseMap.mapLabel("East 4-6"), "East 4-6")
        // Korean writes the parenthesis without a space.
        XCTAssertEqual(VenueBaseMap.mapLabel("국제전시장역(린카이선)"), "국제전시장역")
    }

    func testComposeFailsWithoutASite() throws {
        let streets = try VectorVenueStyle.loadStyle(named: "StreetsLight", bundle: .main)
        let venue = try VectorVenueStyle.loadStyle(named: "VenueLight", bundle: .main)
        let empty: [String: Any] = ["type": "FeatureCollection", "features": []]
        XCTAssertThrowsError(try VectorVenueStyle.compose(streets: streets, venue: venue, baseMap: empty, level: 1)) {
            XCTAssertEqual($0 as? VectorVenueStyle.ComposeError, .missingSite)
        }
    }

    /// A sprite that fails to load fails the whole map, so the style names
    /// none: every image a layer reads is a venue image that the app adds at
    /// run time, none a street icon.
    func testTheComposedStyleNeedsNoRemoteSprite() throws {
        for appearance in [UnifiedMapAppearance.light, .dark] {
            let text = try VectorVenueStyle.styleJSON(for: appearance, level: 1, language: "en")
            let style = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
            XCTAssertNil(style["sprite"])
            let imageKeys: Set<String> = [
                "icon-image", "fill-pattern", "line-pattern", "fill-extrusion-pattern", "background-pattern",
            ]
            let layers = try XCTUnwrap(style["layers"] as? [[String: Any]])
            let imageLayers = layers.filter { layer in
                ["layout", "paint"].contains { section in
                    ((layer[section] as? [String: Any])?.keys).map { !imageKeys.isDisjoint(with: $0) } ?? false
                }
            }
            XCTAssertFalse(imageLayers.isEmpty)
            for layer in imageLayers {
                XCTAssertNotEqual(layer["source"] as? String, "openmaptiles", "\(layer["id"] ?? "")")
            }
        }
    }

    /// The map tells a drawn street map from an unreachable one by the
    /// street layers, none of the venue's.
    @MainActor
    func testTheStreetLayersAreNoneOfTheVenues() throws {
        let json = try VectorVenueStyle.styleJSON(for: .light, level: 1, language: "en")
        let mapView = MLNMapView(frame: CGRect(x: 0, y: 0, width: 200, height: 200), styleJSON: json)
        let style = try XCTUnwrap(mapView.style)
        let streets = UnifiedMapHostView.streetLayerIdentifiers(in: style)
        XCTAssertFalse(streets.isEmpty)
        XCTAssertFalse(streets.contains { $0.hasPrefix("venue-") })
        for id in streets {
            let layer = try XCTUnwrap(style.layer(withIdentifier: id) as? MLNVectorStyleLayer)
            XCTAssertEqual(layer.sourceIdentifier, VectorVenueStyle.streetSourceID)
        }
    }

    func testBundledStyleJSONComposesInBothAppearances() throws {
        for appearance in [UnifiedMapAppearance.light, .dark] {
            let text = try VectorVenueStyle.styleJSON(for: appearance, level: 1, language: "en")
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
            XCTAssertEqual(object["version"] as? Int, 8)
        }
    }

    /// The map reads the composed style from a cache, which a prewarm on a
    /// background thread may be filling at the same time. Every caller gets
    /// the style that composing gives.
    func testTheCachedStyleIsTheComposedStyleAlsoWhenCallersRace() async throws {
        let composed = try VectorVenueStyle.styleJSON(for: .dark, level: 2, language: "en")
        let results = try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0..<4 {
                group.addTask { try VectorVenueStyle.cachedStyleJSON(for: .dark, level: 2, language: "en") }
            }
            return try await group.reduce(into: [String]()) { $0.append($1) }
        }
        func object(_ json: String) throws -> NSDictionary {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? NSDictionary)
        }
        XCTAssertEqual(results.count, 4)
        XCTAssertEqual(Set(results).count, 1, "Every caller gets the one cached style")
        XCTAssertEqual(try object(results[0]), try object(composed))
    }

    // MARK: Zoom

    func testHallBadgesGiveWayToVectorHallNames() {
        XCTAssertTrue(VectorVenueZoom.showsHallBadges(mapZoom: 14))
        XCTAssertTrue(VectorVenueZoom.showsHallBadges(mapZoom: 14.99))
        XCTAssertFalse(VectorVenueZoom.showsHallBadges(mapZoom: VectorVenueZoom.hallLabels))
        XCTAssertFalse(VectorVenueZoom.showsHallBadges(mapZoom: 18))
        let style = try? VectorVenueStyle.loadStyle(named: "VenueLight", bundle: .main)
        let hallLabel = (style?["layers"] as? [[String: Any]])?.first { $0["id"] as? String == "venue-hall-label" }
        XCTAssertEqual(hallLabel?["minzoom"] as? Double, VectorVenueZoom.hallLabels)
    }

    /// No zoom leaves the hall badges half transparent: the iPhone overview
    /// (about zoom 14.7) showed them at half opacity with the zoom-span fade.
    /// The badges are opaque below zoom 15 and gone from it, and a change
    /// runs over a short time instead.
    func testHallBadgesAreNeverHalfTransparentAtRest() {
        var fade = HallBadgeFade()
        XCTAssertEqual(fade.update(mapZoom: 14.75, time: 10, animated: true, cameraIsMoving: true), 1)
        XCTAssertFalse(fade.isRunning)
        XCTAssertEqual(fade.update(mapZoom: 14.75, time: 60, animated: true, cameraIsMoving: true), 1)
    }

    /// The badges hide at once at zoom 15, where MapLibre draws the hall
    /// names, so a hall never shows its badge and its name in one frame.
    /// They return with a short fade.
    func testHallBadgesHideAtOnceAndFadeBackIn() {
        var fade = HallBadgeFade()
        _ = fade.update(mapZoom: 14, time: 0, animated: true, cameraIsMoving: true)
        XCTAssertEqual(fade.update(mapZoom: 15.2, time: 1, animated: true, cameraIsMoving: true), 0)
        XCTAssertFalse(fade.isRunning)
        XCTAssertEqual(fade.update(mapZoom: 14.5, time: 5, animated: true, cameraIsMoving: true), 0)
        XCTAssertTrue(fade.isRunning)
        XCTAssertEqual(fade.update(mapZoom: 14.5, time: 5 + HallBadgeFade.duration / 2, animated: true, cameraIsMoving: true), 0.5, accuracy: 0.001)
        // Zoom 15 during the fade-in hides them at once too.
        XCTAssertEqual(fade.update(mapZoom: 15.1, time: 5 + HallBadgeFade.duration * 0.75, animated: true, cameraIsMoving: true), 0)
        XCTAssertFalse(fade.isRunning)
        _ = fade.update(mapZoom: 14.5, time: 8, animated: true, cameraIsMoving: true)
        XCTAssertEqual(fade.update(mapZoom: 14.5, time: 8 + HallBadgeFade.duration, animated: true, cameraIsMoving: true), 1)
        XCTAssertFalse(fade.isRunning)
    }

    /// Reduce Motion turned on during a fade ends it at once.
    func testAnUnanimatedUpdateEndsARunningFade() {
        var fade = HallBadgeFade()
        _ = fade.update(mapZoom: 15.5, time: 0, animated: true, cameraIsMoving: true)
        _ = fade.update(mapZoom: 14, time: 1, animated: true, cameraIsMoving: true)
        XCTAssertTrue(fade.isRunning)
        XCTAssertEqual(fade.update(mapZoom: 14, time: 1.05, animated: false, cameraIsMoving: true), 1)
        XCTAssertFalse(fade.isRunning)
    }

    /// The scene resets the fade when it fits its first camera: a camera
    /// before the fit (MapLibre's default, above zoom 15) must not make the
    /// fitted iPhone overview fade in from nothing.
    func testAResetTakesTheNextCameraAtOnce() {
        var fade = HallBadgeFade()
        XCTAssertEqual(fade.update(mapZoom: 15.96, time: 0, animated: true, cameraIsMoving: true), 0)
        fade.reset()
        XCTAssertEqual(fade.update(mapZoom: 14.7, time: 0.01, animated: true, cameraIsMoving: true), 1)
        XCTAssertFalse(fade.isRunning)
    }

    /// A slow pinch that hovers around zoom 15 does not make the badges
    /// blink: they hide at 15 and show again only below 14.9.
    func testHallBadgesDoNotBlinkAroundZoom15() {
        var fade = HallBadgeFade()
        _ = fade.update(mapZoom: 14.95, time: 0, animated: false, cameraIsMoving: true)
        XCTAssertEqual(fade.update(mapZoom: 14.95, time: 0, animated: false, cameraIsMoving: true), 1)
        XCTAssertEqual(fade.update(mapZoom: 15.0, time: 1, animated: false, cameraIsMoving: true), 0)
        for (step, zoom) in [14.95, 14.91, 15.02, 14.9, 14.97].enumerated() {
            XCTAssertEqual(fade.update(mapZoom: zoom, time: 2 + Double(step), animated: true, cameraIsMoving: true), 0, "zoom \(zoom)")
            XCTAssertFalse(fade.isRunning, "zoom \(zoom)")
        }
        XCTAssertEqual(fade.update(mapZoom: 14.89, time: 10, animated: false, cameraIsMoving: true), 1)
        // Showing again, the badges stay until zoom 15 itself.
        XCTAssertEqual(fade.update(mapZoom: 14.99, time: 11, animated: false, cameraIsMoving: true), 1)
    }

    /// The hysteresis holds only while the camera moves: a pinch released
    /// at 14.95 after crossing zoom 15 shows the badges again, because the
    /// vector names also hide below 15 and the halls would have no name.
    func testAZoomOutThatRestsBelow15ShowsTheBadgesAgain() {
        var fade = HallBadgeFade()
        _ = fade.update(mapZoom: 14.5, time: 0, animated: true, cameraIsMoving: false)
        XCTAssertEqual(fade.update(mapZoom: 15.2, time: 1, animated: true, cameraIsMoving: true), 0)
        XCTAssertEqual(fade.update(mapZoom: 14.95, time: 2, animated: true, cameraIsMoving: true), 0)
        // The pinch ends here.
        XCTAssertEqual(fade.update(mapZoom: 14.95, time: 3, animated: true, cameraIsMoving: false), 0)
        XCTAssertTrue(fade.isRunning)
        XCTAssertEqual(
            fade.update(mapZoom: 14.95, time: 3 + HallBadgeFade.duration, animated: true, cameraIsMoving: false), 1)
        // At rest at 15 itself they stay hidden.
        XCTAssertEqual(fade.update(mapZoom: 15, time: 4, animated: true, cameraIsMoving: false), 0)
    }

    /// The first value is the one for the first camera, with no fade: the
    /// iPad opens above zoom 15 and never shows the badges.
    func testTheFirstCameraAndReduceMotionTakeNoTime() {
        var fade = HallBadgeFade()
        XCTAssertEqual(fade.update(mapZoom: 15.4, time: 0, animated: true, cameraIsMoving: true), 0)
        XCTAssertFalse(fade.isRunning)
        XCTAssertEqual(fade.update(mapZoom: 14, time: 1, animated: false, cameraIsMoving: true), 1)
        XCTAssertFalse(fade.isRunning)
    }

    // MARK: Scene

    func testFacilitiesInTheBaseMapAreDetected() throws {
        let facility: [String: Any] = ["type": "Feature", "properties": ["class": "facility"], "geometry": NSNull()]
        let hall: [String: Any] = ["type": "Feature", "properties": ["class": "hall"], "geometry": NSNull()]
        XCTAssertTrue(VenueBaseMap.hasFacilities(["type": "FeatureCollection", "features": [hall, facility]]))
        XCTAssertFalse(VenueBaseMap.hasFacilities(["type": "FeatureCollection", "features": [hall]]))
        XCTAssertEqual(VenueBaseMap.bundledHasFacilities, VenueBaseMap.hasFacilities(try VenueBaseMap.load()))
    }

    // MARK: Helpers

    private func composed(level: Int) throws -> [String: Any] {
        try VectorVenueStyle.compose(
            streets: VectorVenueStyle.loadStyle(named: "StreetsLight", bundle: .main),
            venue: VectorVenueStyle.loadStyle(named: "VenueLight", bundle: .main),
            baseMap: VenueBaseMap.withLabels(VenueBaseMap.load(), language: "en"),
            level: level
        )
    }

    private func makeDefaults() throws -> UserDefaults {
        let name = "VectorBaseMapTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: name) }
        return defaults
    }

    private func json(_ object: Any) -> String {
        guard JSONSerialization.isValidJSONObject([object]),
            let data = try? JSONSerialization.data(withJSONObject: [object], options: [.sortedKeys, .fragmentsAllowed])
        else { return "\(object)" }
        return String(decoding: data, as: UTF8.self)
    }
}
