import MapLibre
import StoreKit
import XCTest

@testable import ComiNavi

final class VectorBaseMapTests: XCTestCase {
    // MARK: Switch

    /// The builds and channels a binary can run as, App Review included (a
    /// TestFlight build without the tools, which StoreKit reports as
    /// TestFlight).
    private static let installations: [(AppBuildEnvironment, AppDistributionChannel?, Bool)] = [
        (.debug, nil, false), (.staging, nil, false),
        (.testFlight, .testFlight, true), (.testFlight, .testFlight, false),
        (.testFlight, .appStore, false), (.testFlight, .xcode, true), (.testFlight, nil, false),
    ]

    /// On by default once acceptance round 2 (cominavi/cominavi#86) passes
    /// (cominavi/cominavi#87).
    func testSwitchIsOnByDefault() throws {
        XCTAssertTrue(VectorBaseMapSwitch.defaultValue)
        XCTAssertTrue(VectorBaseMapSwitch.isEnabled(defaults: try makeDefaults()))
    }

    /// The owner's decision: one binary for internal and external testers
    /// and the App Store, with the vector map as a user setting in every
    /// build. The Profile setting takes effect at the next launch in every
    /// build and channel, App Store included, and no launch forgets it.
    func testEveryBuildAndChannelHonoursTheSettingAtTheNextLaunch() throws {
        for (build, distribution, tools) in Self.installations {
            let name = "\(build) \(String(describing: distribution)) tools \(tools)"
            let defaults = try makeDefaults()
            Self.launch(build, distribution, tools, defaults)
            XCTAssertTrue(VectorBaseMapSwitch.isEnabled(defaults: defaults), "default, \(name)")

            defaults.set(false, forKey: VectorBaseMapSwitch.requestKey)
            XCTAssertTrue(VectorBaseMapSwitch.isEnabled(defaults: defaults), "not before launch, \(name)")
            Self.launch(build, distribution, tools, defaults)
            XCTAssertFalse(VectorBaseMapSwitch.isEnabled(defaults: defaults), name)
            // A second launch keeps it.
            Self.launch(build, distribution, tools, defaults)
            XCTAssertFalse(VectorBaseMapSwitch.isEnabled(defaults: defaults), name)

            defaults.set(true, forKey: VectorBaseMapSwitch.requestKey)
            Self.launch(build, distribution, tools, defaults)
            XCTAssertTrue(VectorBaseMapSwitch.isEnabled(defaults: defaults), name)
        }
    }

    /// The App Store build (a TestFlight build without the tools, installed
    /// from the App Store): on by default, with the vector map for C109 and
    /// the raster map for a catalog without a registration (#91), and off
    /// after the user turns the setting off and opens the app again.
    func testTheAppStoreBuildDefaultsOnAndHonoursTheSetting() throws {
        let defaults = try makeDefaults()
        Self.launch(.testFlight, .appStore, false, defaults)
        let switchIsOn = VectorBaseMapSwitch.isEnabled(defaults: defaults)
        XCTAssertTrue(switchIsOn)
        let registered = { (comiketNo: Int) in TableRegistration.bundled(comiketNo: comiketNo) != nil }
        XCTAssertTrue(VectorBaseMapSwitch.isEnabled(forComiket: 109, switchIsOn: switchIsOn, hasRegistration: registered))
        XCTAssertFalse(VectorBaseMapSwitch.isEnabled(forComiket: 105, switchIsOn: switchIsOn, hasRegistration: registered))

        defaults.set(false, forKey: VectorBaseMapSwitch.requestKey)
        Self.launch(.testFlight, .appStore, false, defaults)
        XCTAssertFalse(VectorBaseMapSwitch.isEnabled(defaults: defaults))
    }

    /// The new default does not override a choice that a user made in an
    /// earlier build (2026121203, default off): a user who turned the map
    /// on and then off again keeps it off, and a user who never touched the
    /// setting gets the vector map.
    func testAChoiceFromAnEarlierBuildOutlivesTheNewDefault() throws {
        let turnedOff = try makeDefaults()
        turnedOff.set(false, forKey: VectorBaseMapSwitch.requestKey)
        turnedOff.set(false, forKey: VectorBaseMapSwitch.defaultsKey)
        Self.launch(.testFlight, .appStore, false, turnedOff)
        XCTAssertFalse(VectorBaseMapSwitch.isEnabled(defaults: turnedOff))

        let untouched = try makeDefaults()
        Self.launch(.testFlight, .appStore, false, untouched)
        XCTAssertTrue(VectorBaseMapSwitch.isEnabled(defaults: untouched))
    }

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
    /// TestFlight, and keeps the vector map setting.
    func testABuildWithoutTheToolsForgetsOnlyTheEventLayerChoices() throws {
        let defaults = try makeDefaults()
        defaults.set(true, forKey: VectorBaseMapSwitch.requestKey)
        defaults.set(2, forKey: EventLayerComiket.previewRequestKey)
        Self.launch(.testFlight, .testFlight, true, defaults)
        XCTAssertEqual(defaults.integer(forKey: EventLayerComiket.defaultsKey), EventLayerComiket.previewComiket)

        Self.launch(.testFlight, .testFlight, false, defaults)
        for key in [EventLayerComiket.previewRequestKey, EventLayerComiket.defaultsKey, EventLayerComiket.dayDefaultsKey] {
            XCTAssertNil(defaults.object(forKey: key), key)
        }
        XCTAssertTrue(defaults.bool(forKey: VectorBaseMapSwitch.requestKey))
        XCTAssertTrue(VectorBaseMapSwitch.isEnabled(defaults: defaults))
    }

    /// The unit tests run the Debug build, which never sets the condition.
    func testTheDebugBuildDoesNotCompileInTheTools() {
        XCTAssertFalse(TestBuildTools.isCompiledIn)
    }

    /// cominavi/cominavi#91: the vector map draws only a Comiket that the
    /// app bundles a registration for.
    func testVectorMapNeedsTheComiketsRegistration() {
        let registered: Set = [104, 108]
        for (comiket, switchIsOn, expected) in [(108, true, true), (109, true, false), (108, false, false)] {
            XCTAssertEqual(
                VectorBaseMapSwitch.isEnabled(forComiket: comiket, switchIsOn: switchIsOn) { registered.contains($0) },
                expected,
                "C\(comiket) switch \(switchIsOn)"
            )
        }
    }

    func testLaunchArgumentStringsTurnTheSwitchOnAndOff() throws {
        let defaults = try makeDefaults()
        defaults.set("YES", forKey: VectorBaseMapSwitch.defaultsKey)
        XCTAssertTrue(VectorBaseMapSwitch.isEnabled(defaults: defaults))
        defaults.set("NO", forKey: VectorBaseMapSwitch.defaultsKey)
        XCTAssertFalse(VectorBaseMapSwitch.isEnabled(defaults: defaults))
    }

    /// The Test Build section's event layer day takes effect at launch: the
    /// preview Comiket's layer on the chosen day over the open catalog, and
    /// Off returns to the catalog's own layer and day.
    func testEventLayerPreviewRequestTakesEffectAtLaunch() throws {
        let defaults = try makeDefaults()
        XCTAssertEqual(EventLayerComiket.number(forCatalog: 108, build: .debug, defaults: defaults), 108)
        XCTAssertEqual(EventLayerComiket.day(forCatalogDay: 2, build: .debug, defaults: defaults), 2)

        defaults.set(3, forKey: EventLayerComiket.previewRequestKey)
        XCTAssertEqual(EventLayerComiket.day(forCatalogDay: 2, build: .debug, defaults: defaults), 2, "not before launch")
        Self.launch(.debug, nil, false, defaults)
        XCTAssertEqual(EventLayerComiket.number(forCatalog: 108, build: .debug, defaults: defaults), 109)
        XCTAssertEqual(EventLayerComiket.day(forCatalogDay: 2, build: .debug, defaults: defaults), 3)
        // A TestFlight build whose channel is unknown at launch (as in this
        // test host) ignores the override, like an App Store install.
        XCTAssertEqual(EventLayerComiket.number(forCatalog: 108, build: .testFlight, defaults: defaults), 108)
        XCTAssertEqual(EventLayerComiket.day(forCatalogDay: 2, build: .testFlight, defaults: defaults), 2)

        defaults.set(0, forKey: EventLayerComiket.previewRequestKey)
        Self.launch(.debug, nil, false, defaults)
        XCTAssertEqual(EventLayerComiket.number(forCatalog: 108, build: .debug, defaults: defaults), 108)
        XCTAssertEqual(EventLayerComiket.day(forCatalogDay: 2, build: .debug, defaults: defaults), 2)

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
        VectorBaseMapSwitch.applyRequest(defaults: defaults)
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
            XCTAssertEqual(properties["label"] as? String, name["ja"] as? String)
            if properties["class"] as? String == "label" { labelPoints += 1 }
        }
        XCTAssertGreaterThan(labelPoints, 0)
        let english = VenueBaseMap.withLabels(baseMap, language: "en")
        let hall = try XCTUnwrap((english["features"] as? [[String: Any]])?.first {
            ($0["properties"] as? [String: Any])?["id"] as? String == "label.hall-e1"
        })
        XCTAssertEqual((hall["properties"] as? [String: Any])?["label"] as? String, "East Hall 1")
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
        for id in ["venue-table-blocker", "venue-dot-blocker", "venue-station-blocker"] {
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
    /// 1F text and font of `venue-vertical-destination`.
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

    @MainActor
    func testSceneHidesTheRasterVenueWhenTheVectorMapDrawsIt() {
        let renderer = UnifiedBigSightScene(campus: BigSightCampusScene(
            id: .init(day: 1, mapIDs: []),
            venues: [],
            connections: [],
            bounds: CGRect(x: 0, y: 0, width: 100, height: 100)
        ))
        XCTAssertFalse(renderer.isRasterVenueHidden)
        renderer.drawsVenueFromVectorMap = true
        XCTAssertTrue(renderer.isRasterVenueHidden)
        XCTAssertEqual(renderer.visibleFacilityMarkerCount, 0)
        renderer.drawsVenueFromVectorMap = false
        XCTAssertFalse(renderer.isRasterVenueHidden)
    }

    @MainActor
    func testFacilityIconsStayUntilTheBaseMapHasFacilities() {
        let renderer = UnifiedBigSightScene(campus: BigSightCampusScene(
            id: .init(day: 1, mapIDs: []),
            venues: [],
            connections: [],
            facilities: BigSightMapContextCatalog.permanentFacilities,
            bounds: CGRect(x: -2_000, y: -2_000, width: 4_000, height: 4_000)
        ))
        let rasterCount = renderer.visibleFacilityMarkerCount
        XCTAssertGreaterThan(rasterCount, 0)
        renderer.drawsVenueFromVectorMap = true
        XCTAssertEqual(renderer.visibleFacilityMarkerCount, rasterCount)
        renderer.drawsFacilitiesFromVectorMap = true
        XCTAssertEqual(renderer.visibleFacilityMarkerCount, 0)
    }

    /// A scene made for a base map with facilities builds no facility
    /// icons, and builds them all when the base map stops drawing them.
    @MainActor
    func testASceneBuildsFacilityIconsOnlyWhenItDrawsThem() {
        let campus = BigSightCampusScene(
            id: .init(day: 1, mapIDs: []),
            venues: [],
            connections: [],
            facilities: BigSightMapContextCatalog.permanentFacilities,
            bounds: CGRect(x: -2_000, y: -2_000, width: 4_000, height: 4_000)
        )
        let raster = UnifiedBigSightScene(campus: campus)
        let renderer = UnifiedBigSightScene(campus: campus, drawsFacilitiesFromVectorMap: true)
        renderer.drawsVenueFromVectorMap = true
        XCTAssertEqual(renderer.facilityMarkerCount, 0)
        XCTAssertEqual(renderer.visibleFacilityMarkerCount, 0)
        renderer.drawsFacilitiesFromVectorMap = false
        XCTAssertEqual(renderer.facilityMarkerCount, campus.facilities.count)
        XCTAssertEqual(renderer.visibleFacilityMarkerCount, raster.visibleFacilityMarkerCount)
        XCTAssertGreaterThan(renderer.visibleFacilityMarkerCount, 0)
    }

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
