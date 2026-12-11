import MapLibre
import StoreKit
import XCTest

@testable import ComiNavi

final class VectorBaseMapTests: XCTestCase {
    // MARK: Switch

    func testSwitchIsOffByDefaultInEveryBuild() throws {
        let defaults = try makeDefaults()
        XCTAssertFalse(VectorBaseMapSwitch.defaultValue)
        for build in [AppBuildEnvironment.debug, .staging, .testFlight] {
            for distribution in Self.distributions {
                XCTAssertFalse(
                    VectorBaseMapSwitch.isEnabled(build: build, distribution: distribution, defaults: defaults),
                    "\(build) \(String(describing: distribution))"
                )
            }
        }
    }

    func testDebugAndStagingCanTurnTheSwitchOn() throws {
        let defaults = try makeDefaults()
        defaults.set(true, forKey: VectorBaseMapSwitch.defaultsKey)
        for build in [AppBuildEnvironment.debug, .staging] {
            for distribution in Self.distributions {
                XCTAssertTrue(VectorBaseMapSwitch.isChangeable(in: build, distribution: distribution))
                XCTAssertTrue(VectorBaseMapSwitch.isEnabled(build: build, distribution: distribution, defaults: defaults))
            }
        }
    }

    /// The TestFlight binary is the one the App Store ships (#87): only a
    /// build with the test build tools, installed from TestFlight (or Xcode),
    /// shows and honours the switch. App Review runs in the sandbox, which
    /// StoreKit reports as TestFlight, so a build without the tools must stay
    /// off there too.
    func testTestFlightBuildHonoursTheSwitchOnlyWithTheToolsAndFromTestFlight() throws {
        let defaults = try makeDefaults()
        defaults.set(true, forKey: VectorBaseMapSwitch.defaultsKey)
        let expected: [AppDistributionChannel?: Bool] = [.testFlight: true, .xcode: true, .appStore: false, nil: false]
        for tools in [true, false] {
            for (distribution, isOn) in expected {
                let name = "tools \(tools) \(String(describing: distribution))"
                XCTAssertEqual(
                    VectorBaseMapSwitch.isChangeable(in: .testFlight, distribution: distribution, testBuildTools: tools),
                    isOn && tools,
                    name
                )
                XCTAssertEqual(
                    VectorBaseMapSwitch.isEnabled(
                        build: .testFlight, distribution: distribution, defaults: defaults, testBuildTools: tools),
                    isOn && tools,
                    name
                )
            }
        }
        // Debug and Staging keep the tools without the condition.
        for build in [AppBuildEnvironment.debug, .staging] {
            XCTAssertTrue(VectorBaseMapSwitch.isChangeable(in: build, distribution: nil, testBuildTools: false))
        }
    }

    /// A build without the tools forgets every choice a TestFlight build
    /// with them stored, even where StoreKit says TestFlight (App Review).
    func testABuildWithoutTheToolsForgetsTheTestBuildChoices() throws {
        let defaults = try makeDefaults()
        defaults.set(true, forKey: VectorBaseMapSwitch.requestKey)
        defaults.set(2, forKey: EventLayerComiket.previewRequestKey)
        VectorBaseMapSwitch.applyRequest(build: .testFlight, distribution: .testFlight, defaults: defaults, testBuildTools: true)
        XCTAssertTrue(defaults.bool(forKey: VectorBaseMapSwitch.defaultsKey))
        XCTAssertEqual(defaults.integer(forKey: EventLayerComiket.defaultsKey), EventLayerComiket.previewComiket)

        VectorBaseMapSwitch.applyRequest(build: .testFlight, distribution: .testFlight, defaults: defaults, testBuildTools: false)
        for key in [
            VectorBaseMapSwitch.requestKey, VectorBaseMapSwitch.defaultsKey,
            EventLayerComiket.previewRequestKey, EventLayerComiket.defaultsKey, EventLayerComiket.dayDefaultsKey,
        ] {
            XCTAssertNil(defaults.object(forKey: key), key)
        }
        XCTAssertFalse(
            VectorBaseMapSwitch.isEnabled(build: .testFlight, distribution: .testFlight, defaults: defaults, testBuildTools: false))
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
        XCTAssertTrue(VectorBaseMapSwitch.isEnabled(build: .debug, distribution: nil, defaults: defaults))
        defaults.set("NO", forKey: VectorBaseMapSwitch.defaultsKey)
        XCTAssertFalse(VectorBaseMapSwitch.isEnabled(build: .debug, distribution: nil, defaults: defaults))
    }

    /// The Settings toggle stores a request; launch copies it to the switch,
    /// and an App Store install forgets both.
    func testSettingsRequestTakesEffectAtLaunch() throws {
        let defaults = try makeDefaults()
        VectorBaseMapSwitch.applyRequest(build: .testFlight, distribution: .testFlight, defaults: defaults, testBuildTools: true)
        XCTAssertNil(defaults.object(forKey: VectorBaseMapSwitch.defaultsKey), "no request leaves the switch alone")

        defaults.set(true, forKey: VectorBaseMapSwitch.requestKey)
        XCTAssertFalse(VectorBaseMapSwitch.isEnabled(build: .testFlight, distribution: .testFlight, defaults: defaults, testBuildTools: true))
        VectorBaseMapSwitch.applyRequest(build: .testFlight, distribution: .testFlight, defaults: defaults, testBuildTools: true)
        XCTAssertTrue(VectorBaseMapSwitch.isEnabled(build: .testFlight, distribution: .testFlight, defaults: defaults, testBuildTools: true))

        defaults.set(false, forKey: VectorBaseMapSwitch.requestKey)
        VectorBaseMapSwitch.applyRequest(build: .testFlight, distribution: .testFlight, defaults: defaults, testBuildTools: true)
        XCTAssertFalse(VectorBaseMapSwitch.isEnabled(build: .testFlight, distribution: .testFlight, defaults: defaults, testBuildTools: true))

        defaults.set(true, forKey: VectorBaseMapSwitch.requestKey)
        VectorBaseMapSwitch.applyRequest(build: .testFlight, distribution: .testFlight, defaults: defaults, testBuildTools: true)
        VectorBaseMapSwitch.applyRequest(build: .testFlight, distribution: .appStore, defaults: defaults)
        XCTAssertNil(defaults.object(forKey: VectorBaseMapSwitch.requestKey))
        XCTAssertNil(defaults.object(forKey: VectorBaseMapSwitch.defaultsKey))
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
        VectorBaseMapSwitch.applyRequest(build: .debug, distribution: nil, defaults: defaults)
        XCTAssertEqual(EventLayerComiket.number(forCatalog: 108, build: .debug, defaults: defaults), 109)
        XCTAssertEqual(EventLayerComiket.day(forCatalogDay: 2, build: .debug, defaults: defaults), 3)
        // A TestFlight build whose channel is unknown at launch (as in this
        // test host) ignores the override, like an App Store install.
        XCTAssertEqual(EventLayerComiket.number(forCatalog: 108, build: .testFlight, defaults: defaults), 108)
        XCTAssertEqual(EventLayerComiket.day(forCatalogDay: 2, build: .testFlight, defaults: defaults), 2)

        defaults.set(0, forKey: EventLayerComiket.previewRequestKey)
        VectorBaseMapSwitch.applyRequest(build: .debug, distribution: nil, defaults: defaults)
        XCTAssertEqual(EventLayerComiket.number(forCatalog: 108, build: .debug, defaults: defaults), 108)
        XCTAssertEqual(EventLayerComiket.day(forCatalogDay: 2, build: .debug, defaults: defaults), 2)

        defaults.set(1, forKey: EventLayerComiket.previewRequestKey)
        VectorBaseMapSwitch.applyRequest(build: .testFlight, distribution: .testFlight, defaults: defaults, testBuildTools: true)
        VectorBaseMapSwitch.applyRequest(build: .testFlight, distribution: .appStore, defaults: defaults)
        for key in [EventLayerComiket.previewRequestKey, EventLayerComiket.defaultsKey, EventLayerComiket.dayDefaultsKey] {
            XCTAssertNil(defaults.object(forKey: key), key)
        }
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

    private static let distributions: [AppDistributionChannel?] = [.appStore, .testFlight, .xcode, nil]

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

    func testComposedStyleCoversOpenStreetMapInsideTheSite() throws {
        let style = try composed(level: 4)
        let layers = try XCTUnwrap(style["layers"] as? [[String: Any]])
        let ids = layers.compactMap { $0["id"] as? String }
        let firstVenue = try XCTUnwrap(ids.firstIndex { $0.hasPrefix(VectorVenueStyle.venueLayerPrefix) })
        // Venue layers are on top of every Americana layer, site fill first.
        XCTAssertEqual(ids[firstVenue], "venue-site-fill")
        XCTAssertTrue(ids[firstVenue...].allSatisfy { $0.hasPrefix(VectorVenueStyle.venueLayerPrefix) })
        XCTAssertFalse(ids[..<firstVenue].contains { $0.hasPrefix(VectorVenueStyle.venueLayerPrefix) })

        let symbols = layers[..<firstVenue].filter { $0["type"] as? String == "symbol" }
        XCTAssertFalse(symbols.isEmpty)
        for layer in symbols {
            XCTAssertTrue(json(try XCTUnwrap(layer["filter"])).contains(#"["!",["within",{"#), "\(layer["id"] ?? "")")
        }
        let nonSymbols = layers[..<firstVenue].filter { $0["type"] as? String != "symbol" }
        XCTAssertFalse(nonSymbols.contains { json($0["filter"] ?? []).contains("within") })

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

    func testHallNamesDrawTheirDigitsOnTheBaselineOfLocalCJKGlyphs() throws {
        let venue = try VectorVenueStyle.loadStyle(named: "VenueLight", bundle: .main)
        let original = Dictionary(
            uniqueKeysWithValues: try XCTUnwrap(venue["layers"] as? [[String: Any]]).compactMap { layer in
                (layer["id"] as? String).map { ($0, layer) }
            })
        let layers = try XCTUnwrap(composed(level: 1)["layers"] as? [[String: Any]])
        let hallNames = [
            "venue-hall-label": "Americana-Bold-LocalCJK",
            "venue-hall-name-detail": "Americana-Bold-LocalCJK",
            "venue-hall-other-level-label": "Americana-Regular-LocalCJK",
        ]
        XCTAssertEqual(VectorVenueStyle.localCJKBaselineLayerIDs, Set(hallNames.keys))
        for (id, font) in hallNames {
            let layout = try XCTUnwrap(layers.first { $0["id"] as? String == id }?["layout"] as? [String: Any], id)
            XCTAssertEqual(layout["text-font"] as? [String], [font], id)
            XCTAssertEqual(layout["text-offset"] as? [Double], [0, -VectorVenueStyle.localCJKBaselineShiftEm], id)
        }
        // Every other venue label keeps its font and offset. (The route
        // arrows lose their text for an icon.)
        for layer in layers {
            guard let id = layer["id"] as? String, !VectorVenueStyle.localCJKBaselineLayerIDs.contains(id),
                let before = original[id]?["layout"] as? [String: Any],
                let layout = layer["layout"] as? [String: Any], layout["text-font"] != nil
            else { continue }
            XCTAssertEqual(json(layout["text-font"] ?? NSNull()), json(before["text-font"] ?? NSNull()), id)
            XCTAssertEqual(json(layout["text-offset"] ?? NSNull()), json(before["text-offset"] ?? NSNull()), id)
        }
    }

    func testComposeFailsWithoutASite() throws {
        let americana = try VectorVenueStyle.loadStyle(named: "AmericanaLight", bundle: .main)
        let venue = try VectorVenueStyle.loadStyle(named: "VenueLight", bundle: .main)
        let empty: [String: Any] = ["type": "FeatureCollection", "features": []]
        XCTAssertThrowsError(try VectorVenueStyle.compose(americana: americana, venue: venue, baseMap: empty, level: 1)) {
            XCTAssertEqual($0 as? VectorVenueStyle.ComposeError, .missingSite)
        }
    }

    func testBundledStyleJSONComposesInBothAppearances() throws {
        for appearance in [UnifiedMapAppearance.light, .dark] {
            let text = try VectorVenueStyle.styleJSON(for: appearance, level: 1, language: "en")
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
            XCTAssertEqual(object["version"] as? Int, 8)
        }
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
            americana: VectorVenueStyle.loadStyle(named: "AmericanaLight", bundle: .main),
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
