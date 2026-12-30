import Foundation
import Sentry
import XCTest

@testable import ComiNavi

/// The event layer (cominavi/cominavi#83): decoding, the choice between the
/// cache and the bundled snapshot, refreshes with `ETag`, and what the map
/// draws from it.
@MainActor
final class EventLayerTests: XCTestCase {
    private var cacheDirectory: URL!

    override func setUp() async throws {
        cacheDirectory = FileManager.default.temporaryDirectory.appending(
            path: "EventLayerTests-\(UUID().uuidString)",
            directoryHint: .isDirectory
        )
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: cacheDirectory)
    }

    // MARK: Decoding

    func testFixtureDecodes() throws {
        let layer = try EventLayer.decode(fixtureData(), comiketNo: 109)
        XCTAssertEqual(layer.schemaVersion, 1)
        XCTAssertEqual(layer.informationAsOf, "2026-12-18")
        XCTAssertEqual(layer.days.map(\.day), [1, 2])
        XCTAssertEqual(layer.tickets.first?.entryTime, "10:30")
        XCTAssertEqual(
            Set(layer.features.map(\.featureClass)),
            [.hallUse, .area, .entrance, .queueArea, .route]
        )
    }

    func testBundledSnapshotDecodes() throws {
        let data = try XCTUnwrap(files().bundledData(comiketNo: 109), "comiket-109.json is not bundled")
        let layer = try EventLayer.decode(data, comiketNo: 109)
        XCTAssertEqual(layer.comiketNo, 109)
        XCTAssertFalse(layer.features.isEmpty)
        XCTAssertFalse(layer.tickets.isEmpty)
        // Every route that continues names a segment in the file.
        for route in layer.features where route.featureClass == .route {
            if let next = route.continuesTo {
                XCTAssertNotNil(layer.feature(id: next), route.id)
            }
        }
    }

    func testNewerSchemaVersionIsRejected() throws {
        let data = try fixture { $0["schemaVersion"] = 2 }
        XCTAssertThrowsError(try EventLayer.decode(data, comiketNo: 109)) { error in
            XCTAssertEqual(error as? EventLayer.DecodeError, .newerSchema(2))
        }
    }

    func testMalformedFilesAreRejected() throws {
        XCTAssertThrowsError(try EventLayer.decode(Data("<html>".utf8))) { error in
            XCTAssertEqual(error as? EventLayer.DecodeError, .notJSON)
        }
        let cases: [(String, (inout [String: Any]) -> Void)] = [
            ("schema", { $0["schema"] = "cominavi.base-map" }),
            ("publishedAt", { $0["publishedAt"] = "yesterday" }),
            ("informationAsOf", { $0["informationAsOf"] = "2026-02-31" }),
            ("features", { $0["features"] = "none" }),
            ("class", { Self.editFirstFeature(&$0) { $0["class"] = "shortcut" } }),
            ("source", { Self.editFirstFeature(&$0) { $0["source"] = ["kind": "official"] } }),
            ("source kind", { Self.editFirstFeature(&$0) { $0["source"] = ["kind": "osm", "url": "https://osm.org"] } }),
            ("levels", { Self.editFirstFeature(&$0) { $0["levels"] = [3] } }),
            ("time", { Self.editFirstFeature(&$0) { $0["from"] = "25:00" } }),
            ("coordinates", { Self.editGeometry(&$0, at: 1) { $0["coordinates"] = nil } }),
            ("open ring", { Self.editGeometry(&$0, at: 1) { $0["coordinates"] = [[[139.79, 35.63], [139.80, 35.63], [139.80, 35.64], [139.79, 35.64]]] } }),
            ("short line", { Self.editGeometry(&$0, at: 4) { $0["coordinates"] = [[139.79, 35.63]] } }),
        ]
        for (name, edit) in cases {
            XCTAssertThrowsError(try EventLayer.decode(fixture(edit), comiketNo: 109), name)
        }
        XCTAssertThrowsError(try EventLayer.decode(fixtureData(), comiketNo: 108)) { error in
            XCTAssertEqual(error as? EventLayer.DecodeError, .wrongComiket(109))
        }
    }

    // MARK: Cache and snapshot

    func testOfflineFirstLaunchDrawsTheBundledSnapshot() async throws {
        let transport = StubTransport([.failure(URLError(.notConnectedToInternet))])
        let store = makeStore(transport)
        store.load(comiketNo: 109)
        let bundled = try XCTUnwrap(files().bundledData(comiketNo: 109))
        XCTAssertEqual(store.layer(comiketNo: 109)?.data, bundled)

        let outcome = await store.refresh(comiketNo: 109)
        XCTAssertEqual(outcome, .failed)
        XCTAssertEqual(store.layer(comiketNo: 109)?.data, bundled)
        XCTAssertNil(transport.requests.first?.value(forHTTPHeaderField: "If-None-Match"))
    }

    func testNewerCacheBeatsTheBundledSnapshotAndOlderDoesNot() throws {
        let bundled = try EventLayer.decode(XCTUnwrap(files().bundledData(comiketNo: 109)))

        let newer = try snapshot { $0["publishedAt"] = "2027-12-28T09:00:00+09:00" }
        try files().writeCache(newer, etag: "\"newer\"", comiketNo: 109)
        let first = makeStore(StubTransport([]))
        first.load(comiketNo: 109)
        XCTAssertEqual(first.layer(comiketNo: 109)?.data, newer)

        let older = try snapshot { $0["publishedAt"] = "2026-12-01T09:00:00+09:00" }
        try files().writeCache(older, etag: "\"older\"", comiketNo: 109)
        let second = makeStore(StubTransport([]))
        second.load(comiketNo: 109)
        XCTAssertEqual(second.layer(comiketNo: 109), bundled)
    }

    func testMalformedOrNewerCacheIsSkipped() throws {
        let bundled = try XCTUnwrap(files().bundledData(comiketNo: 109))
        for cached in [
            Data("{".utf8),
            try snapshot {
                $0["schemaVersion"] = 2
                $0["publishedAt"] = "2027-01-01T00:00:00+09:00"
            },
        ] {
            try files().writeCache(cached, etag: "\"x\"", comiketNo: 109)
            let store = makeStore(StubTransport([]))
            store.load(comiketNo: 109)
            XCTAssertEqual(store.layer(comiketNo: 109)?.data, bundled)
        }
    }

    // MARK: Refresh

    func testRefreshSendsTheETagAndKeepsTheLayerOn304() async throws {
        let served = try snapshot { $0["publishedAt"] = "2027-12-20T09:00:00+09:00" }
        let transport = StubTransport([
            .response(200, served, etag: "\"sha256-a\""),
            .response(304, Data(), etag: "\"sha256-a\""),
        ])
        let store = makeStore(transport)

        let first = await store.refresh(comiketNo: 109)
        XCTAssertEqual(first, .updated)
        XCTAssertEqual(store.layer(comiketNo: 109)?.data, served)
        XCTAssertEqual(files().cachedData(comiketNo: 109), served)
        XCTAssertEqual(files().cachedETag(comiketNo: 109), "\"sha256-a\"")

        let second = await store.refresh(comiketNo: 109)
        XCTAssertEqual(second, .notModified)
        XCTAssertEqual(store.layer(comiketNo: 109)?.data, served)

        XCTAssertEqual(transport.requests.count, 2)
        XCTAssertNil(transport.requests[0].value(forHTTPHeaderField: "If-None-Match"))
        XCTAssertEqual(transport.requests[1].value(forHTTPHeaderField: "If-None-Match"), "\"sha256-a\"")
        XCTAssertEqual(transport.requests[1].url?.path(), "/api/v2/event-layers/109")
        XCTAssertEqual(transport.requests[1].cachePolicy, .reloadIgnoringLocalCacheData)
    }

    /// A return to the foreground refreshes the store; the map reads the new
    /// file from it without a relaunch.
    func testForegroundRefreshPicksUpAChangedFile() async throws {
        let morning = try snapshot { $0["publishedAt"] = "2027-12-20T09:00:00+09:00" }
        let corrected = try snapshot {
            $0["publishedAt"] = "2027-12-20T15:00:00+09:00"
            $0["informationAsOf"] = "2027-12-20"
        }
        let transport = StubTransport([
            .response(200, morning, etag: "\"a\""),
            .response(200, corrected, etag: "\"b\""),
        ])
        let store = makeStore(transport)
        store.load(comiketNo: 109)
        _ = await store.refresh(comiketNo: 109)  // launch
        let bundled = try EventLayer.decode(XCTUnwrap(files().bundledData(comiketNo: 109)))
        XCTAssertEqual(store.layer(comiketNo: 109)?.informationAsOf, bundled.informationAsOf)

        let observed = expectation(description: "the map sees the change")
        withObservationTracking {
            _ = store.layer(comiketNo: 109)
        } onChange: {
            observed.fulfill()
        }
        let outcome = await store.refresh(comiketNo: 109)  // foreground
        XCTAssertEqual(outcome, .updated)
        await fulfillment(of: [observed], timeout: 1)
        XCTAssertEqual(store.layer(comiketNo: 109)?.informationAsOf, "2027-12-20")
        XCTAssertEqual(transport.requests.last?.value(forHTTPHeaderField: "If-None-Match"), "\"a\"")
    }

    func testRejectedFileKeepsThePreviousOne() async throws {
        let good = try snapshot { $0["publishedAt"] = "2027-12-20T09:00:00+09:00" }
        let newerSchema = try snapshot {
            $0["schemaVersion"] = 2
            $0["publishedAt"] = "2027-12-21T09:00:00+09:00"
        }
        let transport = StubTransport([
            .response(200, good, etag: "\"good\""),
            .response(200, newerSchema, etag: "\"v2\""),
            .response(200, Data("{\"type\":".utf8), etag: "\"broken\""),
            .response(200, try snapshot {
                $0["publishedAt"] = "2027-12-22T09:00:00+09:00"
                Self.editGeometry(&$0, at: 16) { $0["coordinates"] = nil }  // entrance.east
            }, etag: "\"no-coordinates\""),
        ])
        let store = makeStore(transport)
        _ = await store.refresh(comiketNo: 109)

        let rejectedSchema = await store.refresh(comiketNo: 109)
        XCTAssertEqual(rejectedSchema, .rejected(.newerSchema(2)))
        let rejectedJSON = await store.refresh(comiketNo: 109)
        XCTAssertEqual(rejectedJSON, .rejected(.notJSON))
        let rejectedGeometry = await store.refresh(comiketNo: 109)
        XCTAssertEqual(rejectedGeometry, .rejected(.malformed("entrance.east: geometry")))

        XCTAssertEqual(store.layer(comiketNo: 109)?.data, good)
        XCTAssertEqual(files().cachedData(comiketNo: 109), good)
        XCTAssertEqual(files().cachedETag(comiketNo: 109), "\"good\"")
    }

    func testOlderFileFromTheServiceDoesNotReplaceANewerOne() async throws {
        let older = try snapshot { $0["publishedAt"] = "2026-12-01T09:00:00+09:00" }
        let store = makeStore(StubTransport([.response(200, older, etag: "\"old\"")]))
        store.load(comiketNo: 109)
        let bundled = store.layer(comiketNo: 109)
        let outcome = await store.refresh(comiketNo: 109)
        XCTAssertEqual(outcome, .kept)
        XCTAssertEqual(store.layer(comiketNo: 109), bundled)
    }

    func testRefreshIfDueSkipsNetworkWithinCooldownAndRetriesAfterFailure() async throws {
        var currentNow = Date(timeIntervalSince1970: 1_798_500_000)
        let served = try snapshot { $0["publishedAt"] = "2027-12-20T09:00:00+09:00" }
        let transport = StubTransport([
            .failure(URLError(.notConnectedToInternet)),
            .response(200, served, etag: "\"sha256-a\""),
            .response(304, Data(), etag: "\"sha256-a\""),
        ])
        let store = makeStore(transport, now: { currentNow })

        let first = await store.refreshIfDue(comiketNo: 109)
        XCTAssertEqual(first, .failed)
        XCTAssertEqual(transport.requests.count, 1)

        currentNow = currentNow.addingTimeInterval(10)
        let second = await store.refreshIfDue(comiketNo: 109)
        XCTAssertEqual(second, .updated)
        XCTAssertEqual(transport.requests.count, 2)

        currentNow = currentNow.addingTimeInterval(60)
        let third = await store.refreshIfDue(comiketNo: 109)
        XCTAssertNil(third)
        XCTAssertEqual(transport.requests.count, 2)

        currentNow = currentNow.addingTimeInterval(241)
        let fourth = await store.refreshIfDue(comiketNo: 109)
        XCTAssertEqual(fourth, .notModified)
        XCTAssertEqual(transport.requests.count, 3)
        XCTAssertEqual(transport.requests[2].value(forHTTPHeaderField: "If-None-Match"), "\"sha256-a\"")
    }

    func testUnknownComiketKeepsNoLayer() async {
        let store = makeStore(StubTransport([.response(404, Data(#"{"code":"event_layer_not_found"}"#.utf8), etag: nil)]))
        let outcome = await store.refresh(comiketNo: 104)
        XCTAssertEqual(outcome, .notFound)
        XCTAssertNil(store.layer(comiketNo: 104))
    }

    func testFetcherRetriesTransientServerErrorsAndConnectionLossOnce() async throws {
        let served = try snapshot { $0["publishedAt"] = "2027-12-20T09:00:00+09:00" }

        let badGatewayTransport = StubTransport([
            .response(502, Data("bad gateway".utf8), etag: nil),
            .response(200, served, etag: "\"ok\""),
        ])
        let badGatewayFetcher = EventLayerFetcher(
            origin: URL(string: "https://cominavi.test")!,
            retryDelay: .zero,
            transport: badGatewayTransport.send
        )
        let firstResult = try await badGatewayFetcher.fetch(comiketNo: 109, etag: nil)
        XCTAssertEqual(firstResult, .modified(served, etag: "\"ok\""))
        XCTAssertEqual(badGatewayTransport.requests.count, 2)

        let lostTransport = StubTransport([
            .failure(URLError(.networkConnectionLost)),
            .response(200, served, etag: "\"ok2\""),
        ])
        let lostFetcher = EventLayerFetcher(
            origin: URL(string: "https://cominavi.test")!,
            retryDelay: .zero,
            transport: lostTransport.send
        )
        let secondResult = try await lostFetcher.fetch(comiketNo: 109, etag: nil)
        XCTAssertEqual(secondResult, .modified(served, etag: "\"ok2\""))
        XCTAssertEqual(lostTransport.requests.count, 2)

        let offlineTransport = StubTransport([
            .failure(URLError(.notConnectedToInternet)),
        ])
        let offlineFetcher = EventLayerFetcher(
            origin: URL(string: "https://cominavi.test")!,
            retryDelay: .zero,
            transport: offlineTransport.send
        )
        do {
            _ = try await offlineFetcher.fetch(comiketNo: 109, etag: nil)
            XCTFail("Expected offline error")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .notConnectedToInternet)
        }
        XCTAssertEqual(offlineTransport.requests.count, 1)

        let notFoundTransport = StubTransport([
            .response(404, Data(), etag: nil),
        ])
        let notFoundFetcher = EventLayerFetcher(
            origin: URL(string: "https://cominavi.test")!,
            retryDelay: .zero,
            transport: notFoundTransport.send
        )
        let notFoundResult = try await notFoundFetcher.fetch(comiketNo: 109, etag: nil)
        XCTAssertEqual(notFoundResult, .notFound)
        XCTAssertEqual(notFoundTransport.requests.count, 1)

        // Ensure a 502 followed by connection loss stops at 2 requests (no double retry).
        let mixedTransport = StubTransport([
            .response(502, Data("bad gateway".utf8), etag: nil),
            .failure(URLError(.networkConnectionLost)),
        ])
        let mixedFetcher = EventLayerFetcher(
            origin: URL(string: "https://cominavi.test")!,
            retryDelay: .zero,
            transport: mixedTransport.send
        )
        do {
            _ = try await mixedFetcher.fetch(comiketNo: 109, etag: nil)
            XCTFail("Expected second attempt connection loss to throw")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .networkConnectionLost)
        }
        XCTAssertEqual(mixedTransport.requests.count, 2)

        // 501 Not Implemented must not be retried.
        let notImplementedTransport = StubTransport([
            .response(501, Data(), etag: nil),
        ])
        let notImplementedFetcher = EventLayerFetcher(
            origin: URL(string: "https://cominavi.test")!,
            retryDelay: .zero,
            transport: notImplementedTransport.send
        )
        do {
            _ = try await notImplementedFetcher.fetch(comiketNo: 109, etag: nil)
            XCTFail("Expected 501 to throw")
        } catch let error as EventLayerFetcher.UnexpectedStatus {
            XCTAssertEqual(error.status, 501)
        }
        XCTAssertEqual(notImplementedTransport.requests.count, 1)
    }

    // MARK: Time windows

    func testFilterTimeIsJapanTimeOnlyOnTheSelectedEventDay() throws {
        let layer = try EventLayer.decode(fixtureData())
        // 2026-12-29 10:45 in Japan is 01:45 UTC.
        let dayOneMorning = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-29T01:45:00Z"))
        XCTAssertEqual(EventLayerFeatures.filterTime(layer: layer, day: 1, now: dayOneMorning), "10:45")
        XCTAssertNil(EventLayerFeatures.filterTime(layer: layer, day: 2, now: dayOneMorning))
        let beforeTheEvent = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-06T03:00:00Z"))
        XCTAssertNil(EventLayerFeatures.filterTime(layer: layer, day: 1, now: beforeTheEvent))
        // 23:30 UTC on the 28th is already the 29th in Japan.
        let lateUTC = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-28T23:30:00Z"))
        XCTAssertEqual(EventLayerFeatures.filterTime(layer: layer, day: 1, now: lateUTC), "08:30")
    }

    func testTimeWindowsDecideWhatDraws() throws {
        let layer = try EventLayer.decode(XCTUnwrap(files().bundledData(comiketNo: 109)))
        let plaza = try XCTUnwrap(layer.feature(id: "area.qr-exchange-plaza"))  // from 12:30
        let station = try XCTUnwrap(layer.feature(id: "area.qr-exchange-station"))  // 08:00 to 12:30
        XCTAssertTrue(EventLayerFeatures.isDrawn(station, day: 1, time: "12:29"))
        XCTAssertFalse(EventLayerFeatures.isDrawn(plaza, day: 1, time: "12:29"))
        XCTAssertFalse(EventLayerFeatures.isDrawn(station, day: 1, time: "12:30"))
        XCTAssertTrue(EventLayerFeatures.isDrawn(plaza, day: 1, time: "12:30"))
        // The open detail follows the same filters, and the level.
        XCTAssertTrue(EventLayerFeatures.isShown(station, level: 1, day: 1, time: "12:29"))
        XCTAssertFalse(EventLayerFeatures.isShown(station, level: 2, day: 1, time: "12:29"))
        XCTAssertFalse(EventLayerFeatures.isShown(station, level: 1, day: 1, time: "12:30"))
        // Outside an event day every window draws.
        XCTAssertTrue(EventLayerFeatures.isDrawn(station, day: 1, time: nil))
        XCTAssertTrue(EventLayerFeatures.isDrawn(plaza, day: 1, time: nil))

        // The style filter of an event layer holds the same window.
        let filter = VenueStyleFilter.filter(
            metadata: ["cominavi:filter": true, "cominavi:level": "on", "cominavi:day": true],
            level: 1,
            day: 1,
            time: "12:29"
        )
        let json = String(decoding: try JSONSerialization.data(withJSONObject: filter), as: UTF8.self)
        XCTAssertTrue(json.contains(#"["<=",["get","from"],"12:29"]"#), json)
        XCTAssertTrue(json.contains(#"[">",["get","until"],"12:29"]"#), json)
    }

    // MARK: Map sources

    /// One mark where the route meets the stairs on each level: at that
    /// level's landing, so the route reaches it, named by the stairs.
    func testRouteChangingLevelGetsToAndFromMarksAtItsStairs() throws {
        let data = try XCTUnwrap(files().bundledData(comiketNo: 109))
        let layer = try EventLayer.decode(data)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let baseMap = try VenueBaseMap.load()
        let collection = EventLayerFeatures.eventCollection(layer: layer, data: object, baseMap: baseMap, language: "en")
        let features = try XCTUnwrap(collection["features"] as? [[String: Any]])
        let links = features.filter {
            ($0["properties"] as? [String: Any])?["class"] as? String == EventLayerFeatures.routeLinkClass
        }
        let landings = try XCTUnwrap(
            ((baseMap["features"] as? [[String: Any]])?.first {
                ($0["properties"] as? [String: Any])?["id"] as? String == "vertical.yagura-bridge-north-stairs"
            }?["properties"] as? [String: Any])?["landings"] as? [String: [Double]]
        )
        let toUpper = try XCTUnwrap(links.first { ($0["properties"] as? [String: Any])?["levels"] as? [Int] == [1] })
        let fromLower = try XCTUnwrap(links.first { ($0["properties"] as? [String: Any])?["levels"] as? [Int] == [2] })
        let to = try XCTUnwrap(toUpper["properties"] as? [String: Any])
        let from = try XCTUnwrap(fromLower["properties"] as? [String: Any])
        XCTAssertEqual(to["label"] as? String, "Stairs to 2F")
        XCTAssertEqual(from["label"] as? String, "Stairs from 1F")
        XCTAssertEqual((toUpper["geometry"] as? [String: Any])?["coordinates"] as? [Double], landings["1"])
        XCTAssertEqual((fromLower["geometry"] as? [String: Any])?["coordinates"] as? [Double], landings["2"])
        // The routes end and start there, within a metre (`check.py`): no
        // gap to the mark.
        let routes = try XCTUnwrap(object["features"] as? [[String: Any]])
        func coordinates(_ id: String) throws -> [[Double]] {
            try XCTUnwrap(routes.first { ($0["properties"] as? [String: Any])?["id"] as? String == id }
                .flatMap { ($0["geometry"] as? [String: Any])?["coordinates"] as? [[Double]] })
        }
        for (point, landing) in [
            (try coordinates("route.station-r03-to-yagura").last, landings["1"]),
            (try coordinates("route.yagura-to-west-south-entry").first, landings["2"]),
        ] {
            let point = try XCTUnwrap(point), landing = try XCTUnwrap(landing)
            XCTAssertEqual(point[0], landing[0], accuracy: 0.00001)
            XCTAssertEqual(point[1], landing[1], accuracy: 0.00001)
        }
        // A tap on the mark shows the other level, with the route there.
        XCTAssertEqual(to[EventLayerFeatures.linkLevelProperty] as? Int, 2)
        XCTAssertEqual(to[EventLayerFeatures.linkFeatureIDProperty] as? String, "route.yagura-to-west-south-entry")
        // The text goes to a side clear of the stairs' mark and of the route:
        // on 2F the mark is to the north-west and the route leaves to the
        // south-east.
        for link in [to, from] {
            XCTAssertNotNil(link[EventLayerFeatures.linkAnchorProperty] as? String)
            XCTAssertEqual((link[EventLayerFeatures.linkOffsetProperty] as? [Double])?.count, 2)
        }
        let fromAnchor = try XCTUnwrap(from[EventLayerFeatures.linkAnchorProperty] as? String)
        XCTAssertTrue(["bottom-left", "top-right"].contains(fromAnchor), fromAnchor)
        XCTAssertEqual(from[EventLayerFeatures.linkLevelProperty] as? Int, 1)
        XCTAssertNotNil(from[EventLayerFeatures.linkFeatureIDProperty] as? String)
        // Two segments that meet at the same stairs share one mark per level.
        XCTAssertEqual(links.count, 2)

        let entrance = try XCTUnwrap(features.first {
            ($0["properties"] as? [String: Any])?["id"] as? String == "entrance.east"
        }?["properties"] as? [String: Any])
        XCTAssertEqual(entrance[EventLayerFeatures.ticketTextProperty] as? String, "Early Entry (East) 10:30\nAM Entry 11:00")
        XCTAssertEqual(entrance[EventLayerFeatures.featureIDProperty] as? String, "entrance.east")
        // hallUse has no geometry of its own; it is drawn from the halls.
        XCTAssertFalse(features.contains { ($0["properties"] as? [String: Any])?["class"] as? String == "hallUse" })
    }

    func testARouteLinkTextKeepsClearOfTheStairsAndTheRoute() {
        let point = [139.79, 35.63]
        // Nothing in the way: over the point.
        XCTAssertEqual(EventLayerFeatures.linkPlacement(at: point, awayFrom: []).anchor, "bottom")
        // The route arrives from the south: still over it.
        XCTAssertEqual(EventLayerFeatures.linkPlacement(at: point, awayFrom: [[139.79, 35.629]]).anchor, "bottom")
        // The stairs to the north, the route to the south: beside it.
        let side = EventLayerFeatures.linkPlacement(at: point, awayFrom: [[139.79, 35.631], [139.79, 35.629]])
        XCTAssertTrue(side.anchor.hasSuffix("left") || side.anchor.hasSuffix("right"), side.anchor)
    }

    /// The stairs under a route link draw no "to 2F" text of their own: the
    /// link says the same at the same place. Other stairs keep theirs.
    func testStairsUnderARouteLinkDrawNoDestinationText() throws {
        let layer = try EventLayer.decode(XCTUnwrap(files().bundledData(comiketNo: 109)))
        let stairs = "vertical.yagura-bridge-north-stairs"
        XCTAssertEqual(EventLayerFeatures.linkedVerticalIDs(layer: layer, level: 1, day: 1), [stairs])
        XCTAssertEqual(EventLayerFeatures.linkedVerticalIDs(layer: layer, level: 2, day: nil), [stairs])
        XCTAssertEqual(EventLayerFeatures.linkedVerticalIDs(layer: layer, level: 4, day: 1), [])

        // The text goes; the pictogram, which shares its layer, stays.
        func text(linked: [String]) throws -> String {
            let text = VectorVenueStyle.verticalDestinationText(level: 1, hiding: linked)
            return String(decoding: try JSONSerialization.data(withJSONObject: text), as: UTF8.self)
        }
        XCTAssertTrue(try text(linked: [stairs]).contains(stairs))
        XCTAssertFalse(try text(linked: []).contains(stairs))
        var venue = try VectorVenueStyle.loadStyle(named: "VenueLight", bundle: .main)
        venue["layers"] = VectorVenueStyle.withRuntimeLayers((venue["layers"] as? [[String: Any]]) ?? [])
        let filter = try XCTUnwrap(
            VectorVenueStyle.filters(venue: venue, level: 1, day: 1).first {
                $0.id == VectorVenueStyle.verticalIconLayerID
            }?.filter)
        XCTAssertFalse(String(decoding: try JSONSerialization.data(withJSONObject: filter), as: UTF8.self).contains(stairs))
    }

    func testHallUseJoinsTheBaseMapHallsForTheDay() throws {
        let layer = try EventLayer.decode(XCTUnwrap(files().bundledData(comiketNo: 109)))
        let collection = EventLayerFeatures.hallUseCollection(
            layer: layer,
            baseMap: try VenueBaseMap.load(),
            day: 1,
            time: nil,
            language: "en"
        )
        let features = try XCTUnwrap(collection["features"] as? [[String: Any]])
        let halls = features.compactMap { $0["properties"] as? [String: Any] }.filter { $0["class"] as? String == "hall" }
        let w3 = try XCTUnwrap(halls.first { $0["id"] as? String == "hall.w3" })
        XCTAssertEqual(w3["purpose"] as? String, "corporate")
        XCTAssertEqual(w3["levels"] as? [Int], [4])
        XCTAssertEqual(w3[EventLayerFeatures.featureIDProperty] as? String, "hall-use.w3")
        let labels = features.compactMap { $0["properties"] as? [String: Any] }
            .filter { $0["class"] as? String == EventLayerFeatures.hallUseLabelClass }
        // Circle halls get no purpose text; E4 to E6 are closed.
        XCTAssertFalse(labels.contains { $0["purpose"] as? String == "circles" })
        XCTAssertEqual(labels.first { $0[EventLayerFeatures.featureIDProperty] as? String == "hall-use.e4" }?["label"] as? String, "Not in Use")

        let noDay = EventLayerFeatures.hallUseCollection(
            layer: layer, baseMap: try VenueBaseMap.load(), day: 9, time: nil, language: "en")
        XCTAssertEqual((noDay["features"] as? [Any])?.count, 0)
    }

    func testDetailShowsTicketsWindowAndSource() throws {
        let layer = try EventLayer.decode(XCTUnwrap(files().bundledData(comiketNo: 109)))
        let entrance = try XCTUnwrap(EventLayerFeatureDetail(featureID: "entrance.tft-changing-room", layer: layer, language: "en"))
        XCTAssertEqual(entrance.kind, "Entrance")
        XCTAssertEqual(entrance.tickets, ["Changing Room Early Entry 11:00"])
        XCTAssertEqual(entrance.when, "08:00–11:00")
        XCTAssertEqual(entrance.source, "comiket.co.jp")
        XCTAssertEqual(entrance.sourceURL?.host(), "www.comiket.co.jp")
        XCTAssertEqual(entrance.checkedOn, try XCTUnwrap(layer.feature(id: "entrance.tft-changing-room")).checkedOn)

        let hall = try XCTUnwrap(EventLayerFeatureDetail(
            featureID: "hall-use.w3", layer: layer, hallNames: VenueBaseMap.bundledHallNames, language: "en"))
        XCTAssertEqual(hall.title, "West Hall 3")
        XCTAssertEqual(hall.kind, "Corporate Booths")
        XCTAssertNil(hall.when)

        let cosplay = try XCTUnwrap(EventLayerFeatureDetail(featureID: "area.cosplay-garden-d3", layer: layer, language: "en"))
        XCTAssertEqual(cosplay.when, "Day 3 · 10:30–16:00")
    }

    func testTheMapOfOneDayShowsNoDayList() throws {
        let layer = try EventLayer.decode(XCTUnwrap(files().bundledData(comiketNo: 109)))
        // On the map of day 3, a day-3 feature names only its hours.
        let shown = try XCTUnwrap(EventLayerFeatureDetail(featureID: "area.cosplay-garden-d3", layer: layer, day: 3, language: "en"))
        XCTAssertEqual(shown.when, "10:30–16:00")
        XCTAssertEqual(shown.from, "10:30")
        XCTAssertEqual(shown.until, "16:00")
        // Another day's map keeps the list, as the accessibility value does.
        let other = try XCTUnwrap(EventLayerFeatureDetail(featureID: "area.cosplay-garden-d3", layer: layer, day: 1, language: "en"))
        XCTAssertEqual(other.when, "Day 3 · 10:30–16:00")
    }

    func testTheTimeLineRunsByStartThenEnd() {
        func detail(_ id: String, from: String?, until: String?) -> EventLayerFeatureDetail {
            EventLayerFeatureDetail(
                id: id, title: id, kind: "", when: nil, from: from, until: until,
                source: "", sourceURL: nil, checkedOn: "2026-12-06", information: "")
        }
        let details = [
            detail("cosplay", from: "12:00", until: "16:30"),
            detail("all-day", from: nil, until: nil),
            detail("queue", from: nil, until: "10:30"),
            detail("afternoon", from: "12:00", until: nil),
        ]
        XCTAssertEqual(details.sorted(by: EventLayerFeatureDetail.timeOrder).map(\.id), ["queue", "all-day", "cosplay", "afternoon"])
        XCTAssertEqual(details[0].windowText, "12:00–16:30")
        XCTAssertEqual(details[1].windowText, "All Day")
        XCTAssertEqual(details[2].windowText, "Until 10:30")
        XCTAssertEqual(details[3].windowText, "From 12:00")
    }

    func testEventFeatureDetailStatesTheInformationDate() throws {
        let layer = try EventLayer.decode(fixtureData())
        let entrance = try XCTUnwrap(layer.features.first { $0.featureClass == .entrance })
        let detail = try XCTUnwrap(EventLayerFeatureDetail(
            featureID: entrance.id, layer: layer, language: "en", locale: Locale(identifier: "en_US")))
        let information = try XCTUnwrap(detail.information)
        XCTAssertTrue(information.contains(EventLayerFeatures.dateText(layer.informationAsOf, locale: Locale(identifier: "en_US"))), information)
        XCTAssertTrue(information.contains("Staff directions on the day take priority"), information)
        XCTAssertFalse(information.contains(":"), "The statement names a date, not a time of day: \(information)")
    }

    func testInformationLineNamesTheDate() {
        let text = EventLayerFeatures.informationText(asOf: "2026-12-04", locale: Locale(identifier: "en_US"))
        XCTAssertTrue(text.contains("Dec 4, 2026"), text)
        XCTAssertTrue(text.contains("Staff directions on the day take priority"), text)
    }

    // MARK: Style

    func testStyleAddsRouteLinksArrowheadsAndHallPurposes() throws {
        let venue = try VectorVenueStyle.loadStyle(named: "VenueLight", bundle: .main)
        let layers = VectorVenueStyle.withRuntimeLayers(try XCTUnwrap(venue["layers"] as? [[String: Any]]))
        let ids = layers.compactMap { $0["id"] as? String }
        let arrow = try XCTUnwrap(ids.firstIndex(of: VectorVenueStyle.routeArrowLayerID))
        XCTAssertEqual(ids[arrow + 1], VectorVenueStyle.routeLinkLayerID)
        XCTAssertEqual(ids[arrow + 2], VectorVenueStyle.hallUseLabelLayerID)

        let arrowLayout = try XCTUnwrap(layers[arrow]["layout"] as? [String: Any])
        XCTAssertEqual(arrowLayout["icon-image"] as? String, VectorVenueStyle.routeArrowImageName)
        XCTAssertNil(arrowLayout["text-field"])
        XCTAssertEqual(layers[arrow]["minzoom"] as? Double, 15.5)

        let link = layers[arrow + 1]
        XCTAssertEqual(link["minzoom"] as? Double, 15.5)
        let filter = VectorVenueStyle.layer(layer: link, level: 2, day: 1, time: "09:00")["filter"]
        let json = String(decoding: try JSONSerialization.data(withJSONObject: XCTUnwrap(filter)), as: UTF8.self)
        XCTAssertTrue(json.contains(#""routeLink""#), json)
        XCTAssertTrue(json.contains(#"["in",1,["get","days"]]"#), json)

        let entrance = try XCTUnwrap(layers.first { $0["id"] as? String == VectorVenueStyle.entranceLabelLayerID })
        let field = String(
            decoding: try JSONSerialization.data(withJSONObject: XCTUnwrap((entrance["layout"] as? [String: Any])?["text-field"])),
            as: UTF8.self
        )
        XCTAssertTrue(field.contains(EventLayerFeatures.ticketTextProperty), field)
    }

    func testShortNamesLabelAreasAndRoutesAndAConditionalRouteIsDimmer() throws {
        let data = try XCTUnwrap(files().bundledData(comiketNo: 109))
        let layer = try EventLayer.decode(data)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(layer.feature(id: "route.west-waiting-line-detour")?.conditional, true)
        XCTAssertEqual(layer.feature(id: "route.station-r03-to-tft")?.conditional, false)

        let baseMap = try VenueBaseMap.load()
        func features(_ language: String) throws -> [[String: Any]] {
            let collection = EventLayerFeatures.eventCollection(layer: layer, data: object, baseMap: baseMap, language: language)
            return try XCTUnwrap(collection["features"] as? [[String: Any]]).compactMap { $0["properties"] as? [String: Any] }
        }
        let english = try features("en")
        // One label point per area with a short name, and none for a route.
        let points = english.filter { $0["class"] as? String == EventLayerFeatures.areaLabelClass }
        let named = layer.features.filter { $0.featureClass == .area && $0.shortName != nil }
        XCTAssertEqual(points.compactMap { $0[EventLayerFeatures.featureIDProperty] as? String }.sorted(), named.map(\.id).sorted())
        let qr = try XCTUnwrap(points.first { $0["id"] as? String == "area.qr-exchange-station" })
        XCTAssertEqual(qr[EventLayerFeatures.shortLabelProperty] as? String, "QR exchange")
        let japanese = try features("ja").first {
            $0["id"] as? String == "area.qr-exchange-station" && $0["class"] as? String == EventLayerFeatures.areaLabelClass
        }
        XCTAssertEqual(japanese?[EventLayerFeatures.shortLabelProperty] as? String, "QR引換")
        // A route draws its short name along its own line.
        let detour = try XCTUnwrap(english.first { $0["id"] as? String == "route.west-waiting-line-detour" })
        XCTAssertNotNil(detour[EventLayerFeatures.shortLabelProperty] as? String)
        XCTAssertEqual(detour["conditional"] as? Bool, true)

        // The arrowheads keep the dimmer opacity and the line's left offset.
        let venue = try VectorVenueStyle.loadStyle(named: "VenueLight", bundle: .main)
        let layers = VectorVenueStyle.withRuntimeLayers(try XCTUnwrap(venue["layers"] as? [[String: Any]]))
        let arrow = try XCTUnwrap(layers.first { $0["id"] as? String == VectorVenueStyle.routeArrowLayerID })
        let opacity = try XCTUnwrap((arrow["paint"] as? [String: Any])?["icon-opacity"])
        let json = String(decoding: try JSONSerialization.data(withJSONObject: opacity), as: UTF8.self)
        XCTAssertTrue(json.contains("conditional"), json)
        XCTAssertEqual((arrow["layout"] as? [String: Any])?["icon-offset"] as? [Double], [0, -2.2])
        // The dashed line of a conditional route is a layer of its own.
        let line = try XCTUnwrap(layers.first { $0["id"] as? String == "venue-event-route-line" })
        let lineFilter = String(
            decoding: try JSONSerialization.data(withJSONObject: XCTUnwrap(line["filter"])), as: UTF8.self)
        XCTAssertTrue(lineFilter.contains("conditional"), lineFilter)
        XCTAssertNotNil(layers.first { $0["id"] as? String == "venue-event-route-conditional" })
    }

    // MARK: Closed areas

    func testClosedAreaHidesItsFacilitiesOnItsLevelAndDays() throws {
        let data = try snapshot { Self.appendClosedArea(&$0, days: [1, 2, 3]) }
        let layer = try EventLayer.decode(data)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let baseMap = try VenueBaseMap.load()
        let closed = try XCTUnwrap(layer.feature(id: "area.closed-test-strip"))
        XCTAssertTrue(closed.isClosedArea)

        func hidden(level: Int, day: Int?, time: String? = nil) -> [String] {
            EventLayerFeatures.closedFacilityIDs(
                layer: layer, data: object, baseMap: baseMap, level: level, day: day, time: time)
        }
        // The toilets along the closed upper floor, not the ones further
        // out on 2F, nor the 1F toilets under it.
        XCTAssertEqual(
            Set(hidden(level: 2, day: 1).filter { $0.hasPrefix("facility.toilet") }),
            ["facility.toilet-east-2f-01", "facility.toilet-east-2f-02", "facility.toilet-east-2f-04", "facility.toilet-east-2f-06"]
        )
        XCTAssertEqual(hidden(level: 2, day: nil), hidden(level: 2, day: 1))
        XCTAssertEqual(hidden(level: 1, day: 1), [])
        XCTAssertEqual(hidden(level: 4, day: 1), [])

        let dayThree = try EventLayer.decode(snapshot { Self.appendClosedArea(&$0, days: [3]) })
        XCTAssertEqual(
            EventLayerFeatures.closedFacilityIDs(layer: dayThree, data: object, baseMap: baseMap, level: 2, day: 1, time: nil),
            []
        )

        // The facility layers leave them out; no other layer changes.
        let venue = try VectorVenueStyle.loadStyle(named: "VenueLight", bundle: .main)
        let filters = Dictionary(
            uniqueKeysWithValues: VectorVenueStyle.filters(
                venue: venue, level: 2, day: 1, hiddenFacilityIDs: hidden(level: 2, day: 1)
            ).map { ($0.id, String(decoding: try! JSONSerialization.data(withJSONObject: $0.filter), as: UTF8.self)) }
        )
        XCTAssertTrue(try XCTUnwrap(filters["venue-facility"]).contains("facility.toilet-east-2f-04"))
        XCTAssertTrue(try XCTUnwrap(filters["venue-facility-label"]).contains("facility.toilet-east-2f-04"))
        // Its collision blocker too, so it keeps no place from an open facility's label.
        XCTAssertFalse(try XCTUnwrap(filters["venue-hall-fill"]).contains("facility.toilet"))

        // Drawn with "Closed" over its name, and named as closed in its detail.
        let collection = EventLayerFeatures.eventCollection(layer: layer, data: object, baseMap: baseMap, language: "en")
        // One label point inside the area, which keeps its filters.
        let labels = try XCTUnwrap(collection["features"] as? [[String: Any]]).filter {
            ($0["properties"] as? [String: Any])?["class"] as? String == EventLayerFeatures.closedLabelClass
        }
        XCTAssertEqual(labels.count, 1)
        let properties = try XCTUnwrap(labels.first?["properties"] as? [String: Any])
        XCTAssertEqual(properties[EventLayerFeatures.closedTextProperty] as? String, "Closed")
        XCTAssertEqual(properties["label"] as? String, "East Halls 4-6, 2F")
        XCTAssertEqual(properties[EventLayerFeatures.featureIDProperty] as? String, "area.closed-test-strip")
        XCTAssertEqual(properties["levels"] as? [Int], [2])
        let point = try XCTUnwrap((labels.first?["geometry"] as? [String: Any])?["coordinates"] as? [Double])
        let polygon = try XCTUnwrap(
            (object["features"] as? [[String: Any]])?.last.flatMap { ($0["geometry"] as? [String: Any])?["coordinates"] as? [[[Double]]] }
        )
        XCTAssertTrue(EventLayerFeatures.polygon(polygon, contains: point))
        // A U shape, whose centroid is outside it, still gets a point inside.
        let u: [[[Double]]] = [[[0, 0], [3, 0], [3, 3], [2, 3], [2, 1], [1, 1], [1, 3], [0, 3], [0, 0]]]
        XCTAssertTrue(EventLayerFeatures.polygon(u, contains: try XCTUnwrap(EventLayerFeatures.labelPoint(u))))
        // A ring around an open courtyard: the point is on the ring, not in
        // the courtyard.
        let courtyard: [[[Double]]] = [
            [[0, 0], [4, 0], [4, 4], [0, 4], [0, 0]],
            [[1, 1], [1, 3], [3, 3], [3, 1], [1, 1]],
        ]
        XCTAssertTrue(
            EventLayerFeatures.polygon(courtyard, contains: try XCTUnwrap(EventLayerFeatures.labelPoint(courtyard))))
        let detail = try XCTUnwrap(EventLayerFeatureDetail(featureID: "area.closed-test-strip", layer: layer, language: "en"))
        XCTAssertEqual(detail.kind, "Closed Area")
    }

    func testBundledSnapshotClosesTheEastUpperFloorFacilities() throws {
        let data = try XCTUnwrap(files().bundledData(comiketNo: 109))
        let layer = try EventLayer.decode(data)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let hidden = EventLayerFeatures.closedFacilityIDs(
            layer: layer, data: object, baseMap: try VenueBaseMap.load(), level: 2, day: 1, time: nil)
        for id in [
            "facility.toilet-east-2f-01", "facility.toilet-east-2f-02", "facility.toilet-east-2f-04",
            "facility.toilet-east-2f-06", "facility.food-royal-cafeteria", "facility.food-cc-curry",
        ] {
            XCTAssertTrue(hidden.contains(id), id)
        }
        XCTAssertFalse(hidden.contains("facility.toilet-east-2f-03"))
    }

    func testUnknownKindDecodesAsAPlainAreaOrRoute() throws {
        let layer = try EventLayer.decode(snapshot { object in
            guard var features = object["features"] as? [[String: Any]] else { return }
            for index in features.indices {
                guard var properties = features[index]["properties"] as? [String: Any] else { continue }
                switch properties["id"] as? String {
                case "area.cosplay-garden-d3": properties["kind"] = "stage"
                case "route.station-u11-to-east": properties["kind"] = "shuttle"
                default: continue
                }
                features[index]["properties"] = properties
            }
            object["features"] = features
        })
        let area = try XCTUnwrap(EventLayerFeatureDetail(featureID: "area.cosplay-garden-d3", layer: layer, language: "en"))
        XCTAssertEqual(area.kind, "Event Area")
        XCTAssertFalse(try XCTUnwrap(layer.feature(id: "area.cosplay-garden-d3")).isClosedArea)
        XCTAssertNotNil(EventLayerFeatureDetail(featureID: "route.station-u11-to-east", layer: layer, language: "en"))
    }

    func testStyleHatchesAndLabelsClosedAreas() throws {
        let venue = try VectorVenueStyle.loadStyle(named: "VenueLight", bundle: .main)
        let layers = VectorVenueStyle.withRuntimeLayers(try XCTUnwrap(venue["layers"] as? [[String: Any]]))
        let ids = layers.compactMap { $0["id"] as? String }
        let outline = try XCTUnwrap(ids.firstIndex(of: "venue-event-area-outline"))
        XCTAssertEqual(ids[outline + 1], VectorVenueStyle.closedFillLayerID)
        XCTAssertEqual(ids.last, VectorVenueStyle.closedLabelLayerID)
        let fill = layers[outline + 1]
        XCTAssertEqual((fill["paint"] as? [String: Any])?["fill-pattern"] as? String, VectorVenueStyle.closedHatchImageName)
        XCTAssertEqual(fill["minzoom"] as? Double, 15.5)
        let filter = VectorVenueStyle.layer(layer: fill, level: 2, day: 1)["filter"]
        let json = String(decoding: try JSONSerialization.data(withJSONObject: XCTUnwrap(filter)), as: UTF8.self)
        XCTAssertTrue(json.contains(#"["==",["get","kind"],"closed"]"#), json)
        XCTAssertTrue(json.contains(#"["in",2,["get","levels"]]"#), json)
    }

    // MARK: First-aid rooms

    func testFirstAidRoomsGetAnIconPointAndReplaceTheVenueFirstAidRooms() throws {
        let data = try snapshot { Self.appendFirstAidRooms(&$0) }
        let layer = try EventLayer.decode(data)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let baseMap = try VenueBaseMap.load()
        let rooms = layer.features.filter(\.isFirstAid)
        XCTAssertEqual(rooms.map(\.id), ["area.first-aid-test-east-1", "area.first-aid-test-south-2f"])
        XCTAssertFalse(rooms.contains(where: \.isClosedArea))

        // One icon point inside each room, which keeps its level and days.
        let collection = EventLayerFeatures.eventCollection(layer: layer, data: object, baseMap: baseMap, language: "en")
        let features = try XCTUnwrap(collection["features"] as? [[String: Any]])
        let points = features.filter {
            ($0["properties"] as? [String: Any])?["class"] as? String == EventLayerFeatures.firstAidLabelClass
        }
        XCTAssertEqual(points.count, 2)
        let east = try XCTUnwrap(points.first {
            ($0["properties"] as? [String: Any])?[EventLayerFeatures.featureIDProperty] as? String
                == "area.first-aid-test-east-1"
        })
        let properties = try XCTUnwrap(east["properties"] as? [String: Any])
        XCTAssertEqual(properties["levels"] as? [Int], [1])
        XCTAssertEqual(properties["days"] as? [Int], [1, 2])
        XCTAssertNil(properties[EventLayerFeatures.closedTextProperty])
        XCTAssertEqual(properties["label"] as? String, "First aid room")
        XCTAssertTrue(
            EventLayerFeatures.polygon(
                Self.eastFirstAidRoom,
                contains: try XCTUnwrap((east["geometry"] as? [String: Any])?["coordinates"] as? [Double])))

        // While the layer draws a first-aid room, the venue's own first-aid
        // rooms are hidden on every level, and nothing else is.
        func hidden(_ layer: EventLayer, _ object: [String: Any], level: Int, day: Int?, time: String? = nil) -> Set<String> {
            Set(EventLayerFeatures.closedFacilityIDs(
                layer: layer, data: object, baseMap: baseMap, level: level, day: day, time: time))
        }
        let venueRooms: Set = ["facility.first-aid-east", "facility.first-aid-west"]
        XCTAssertEqual(hidden(layer, object, level: 1, day: 1), venueRooms)
        XCTAssertEqual(hidden(layer, object, level: 1, day: 3), venueRooms)
        XCTAssertEqual(hidden(layer, object, level: 1, day: nil), venueRooms)
        // Before and after the rooms' hours (07:30-18:00) too.
        XCTAssertEqual(hidden(layer, object, level: 1, day: 1, time: "06:00"), venueRooms)
        XCTAssertEqual(hidden(layer, object, level: 1, day: 1, time: "18:00"), venueRooms)
        // The south room is for day 3 only, the east room for days 1 and 2.
        let eastOnly = try snapshot { Self.appendFirstAidRooms(&$0, southDays: []) }
        let eastOnlyObject = try XCTUnwrap(JSONSerialization.jsonObject(with: eastOnly) as? [String: Any])
        XCTAssertEqual(hidden(try EventLayer.decode(eastOnly), eastOnlyObject, level: 1, day: 3), [])
        // Without first-aid rooms, the venue's rooms stay. The layer has
        // no closed areas either, so nothing is hidden.
        let plain = try snapshot { $0["features"] = Self.withoutFirstAidAndClosedAreas($0) }
        let plainObject = try XCTUnwrap(JSONSerialization.jsonObject(with: plain) as? [String: Any])
        XCTAssertEqual(hidden(try EventLayer.decode(plain), plainObject, level: 1, day: 1), [])

        let detail = try XCTUnwrap(EventLayerFeatureDetail(featureID: "area.first-aid-test-east-1", layer: layer, language: "en"))
        XCTAssertEqual(detail.kind, "First Aid")
    }

    func testStyleDrawsFirstAidRoomsInTheEntranceGreen() throws {
        for name in ["VenueLight", "VenueDark"] {
            let venue = try VectorVenueStyle.loadStyle(named: name, bundle: .main)
            let source = try XCTUnwrap(venue["layers"] as? [[String: Any]])
            let green = try XCTUnwrap(
                (source.first { $0["id"] as? String == "venue-event-entrance-label" }?["paint"] as? [String: Any])?[
                    "text-color"] as? String)
            let layers = VectorVenueStyle.withRuntimeLayers(source)
            let ids = layers.compactMap { $0["id"] as? String }
            // Above the other event layers, below the closed labels.
            let icon = try XCTUnwrap(ids.firstIndex(of: VectorVenueStyle.firstAidLayerID))
            XCTAssertEqual(ids[icon + 1], VectorVenueStyle.closedLabelLayerID, name)
            let layer = layers[icon]
            let layout = try XCTUnwrap(layer["layout"] as? [String: Any])
            XCTAssertEqual(layout["icon-image"] as? String, VectorVenueStyle.firstAidIconName, name)
            XCTAssertEqual((layer["paint"] as? [String: Any])?["text-color"] as? String, green, name)
            let filter = VectorVenueStyle.layer(layer: layer, level: 1, day: 3)["filter"]
            let json = String(decoding: try JSONSerialization.data(withJSONObject: XCTUnwrap(filter)), as: UTF8.self)
            XCTAssertTrue(json.contains(EventLayerFeatures.firstAidLabelClass), json)
            XCTAssertTrue(json.contains(#"["in",1,["get","levels"]]"#), json)
            XCTAssertTrue(json.contains(#"["in",3,["get","days"]]"#), json)
            // The area fill and outline match the kind to the same green.
            for id in ["venue-event-area-fill", "venue-event-area-outline"] {
                let paint = try XCTUnwrap(layers.first { $0["id"] as? String == id }?["paint"] as? [String: Any])
                let match = try XCTUnwrap((paint["fill-color"] ?? paint["line-color"]) as? [Any])
                let index = try XCTUnwrap(match.firstIndex { $0 as? String == EventLayerFeatures.firstAidKind })
                XCTAssertEqual(match[index + 1] as? String, green, "\(name) \(id)")
                XCTAssertEqual(match.filter { $0 as? String == EventLayerFeatures.firstAidKind }.count, 1)
            }
        }
        XCTAssertEqual(FirstAidIcon.make().size, FirstAidIcon.size)
    }

    /// The East Hall 1 organizer's office.
    private static let eastFirstAidRoom: [[[Double]]] = [[
        [139.7970204, 35.6311269], [139.7971908, 35.6312109], [139.7971428, 35.631276],
        [139.7969724, 35.631192], [139.7970204, 35.6311269],
    ]]

    /// Two first-aid rooms, in place of the snapshot's own first-aid rooms
    /// and closed areas: East Hall 1 on 1F for days 1 and 2, and South Hall
    /// 1 on 2F for `southDays`.
    private static func appendFirstAidRooms(_ object: inout [String: Any], southDays: [Int] = [3]) {
        var features = withoutFirstAidAndClosedAreas(object)
        func room(_ id: String, _ rings: [[[Double]]], level: Int, days: [Int], name: String) -> [String: Any] {
            [
                "type": "Feature",
                "geometry": ["type": "Polygon", "coordinates": rings] as [String: Any],
                "properties": [
                    "id": id, "class": "area", "kind": "firstAid", "levels": [level], "days": days,
                    "name": ["ja": "救護室", "en": name],
                    "source": ["kind": "official", "url": "https://www.comiket.co.jp/"],
                    "from": "07:30", "until": "18:00", "checkedOn": "2026-12-06",
                ] as [String: Any],
            ]
        }
        features.append(room(
            "area.first-aid-test-east-1", eastFirstAidRoom, level: 1, days: [1, 2],
            name: "First aid room (East Hall 1 organizer's office)"))
        if !southDays.isEmpty {
            features.append(room(
                "area.first-aid-test-south-2f",
                [[
                    [139.7950661, 35.627433], [139.7950168, 35.6274931], [139.7949434, 35.6274527],
                    [139.7949927, 35.6273927], [139.7950661, 35.627433],
                ]],
                level: 2, days: southDays, name: "First aid room (South Hall 1, 2F)"))
        }
        object["features"] = features
    }

    /// A closed strip along the E4 to E6 upper floor, levels [2], in place
    /// of the snapshot's own closed areas and first-aid rooms (which hide
    /// the venue's first-aid rooms).
    private static func appendClosedArea(_ object: inout [String: Any], days: [Int]) {
        var features = withoutFirstAidAndClosedAreas(object)
        features.append([
            "type": "Feature",
            "geometry": [
                "type": "Polygon",
                "coordinates": [[
                    [139.7970218, 35.6317947], [139.7989078, 35.6327157], [139.7990131, 35.6325],
                    [139.7971271, 35.631579], [139.7970218, 35.6317947],
                ]],
            ] as [String: Any],
            "properties": [
                "id": "area.closed-test-strip",
                "class": "area",
                "kind": "closed",
                "levels": [2],
                "days": days,
                "name": ["ja": "東4〜6ホール 2階", "en": "East Halls 4-6, 2F"],
                "source": ["kind": "official", "url": "https://www.bigsight.jp/"],
                "checkedOn": "2026-12-06",
            ] as [String: Any],
        ])
        object["features"] = features
    }

    func testForegroundRefreshPropagatesItsOwnTraceWithoutAUIParent() async throws {
        XCTAssertNil(Workflow.current)
        let root = SentrySDK.startTransaction(name: "map.event_layer", operation: "app.workflow", bindToScope: false)
        let transport = StubTransport([.response(304, Data(), etag: nil)])
        let store = EventLayerStore(
            fetcher: EventLayerFetcher(origin: URL(string: "https://cominavi.net")!, transport: transport.send),
            files: files(), makeWorkflow: { Workflow(.layer, transaction: root) }
        )
        let outcome = await store.refresh(comiketNo: 109)
        XCTAssertEqual(outcome, .notModified)
        XCTAssertEqual(transport.requests.count, 1)
        let request = try XCTUnwrap(transport.requests.first)
        let child = try XCTUnwrap(request.value(forHTTPHeaderField: "sentry-trace"))
        XCTAssertEqual(child.prefix(32), root.toTraceHeader().value().prefix(32))
        XCTAssertNotEqual(child, root.toTraceHeader().value())
        XCTAssertEqual(request.value(forHTTPHeaderField: "baggage"), root.baggageHttpHeader())
        XCTAssertTrue(root.isFinished)
    }

    // MARK: Helpers

    /// The snapshot's features without its first-aid rooms and closed
    /// areas, which hide base map facilities.
    private static func withoutFirstAidAndClosedAreas(_ object: [String: Any]) -> [[String: Any]] {
        ((object["features"] as? [[String: Any]]) ?? []).filter {
            let kind = ($0["properties"] as? [String: Any])?["kind"] as? String
            return kind != EventLayerFeatures.firstAidKind && kind != EventLayerFeatures.closedKind
        }
    }

    private func files() -> EventLayerFiles {
        EventLayerFiles(cacheDirectory: cacheDirectory, bundle: .main)
    }

    private func makeStore(_ transport: StubTransport, now: @escaping () -> Date = { Date() }) -> EventLayerStore {
        EventLayerStore(
            fetcher: EventLayerFetcher(origin: URL(string: "https://cominavi.test")!, transport: transport.send),
            files: files(),
            now: now
        )
    }

    private func fixtureData() throws -> Data {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appending(path: "Tools/MapData/fixtures/event-layer.fixture.json")
        return try Data(contentsOf: url)
    }

    private func fixture(_ edit: (inout [String: Any]) -> Void) throws -> Data {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: fixtureData()) as? [String: Any])
        edit(&object)
        return try JSONSerialization.data(withJSONObject: object)
    }

    /// The bundled C109 snapshot with `edit` applied.
    private func snapshot(_ edit: (inout [String: Any]) -> Void) throws -> Data {
        let data = try XCTUnwrap(files().bundledData(comiketNo: 109))
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        edit(&object)
        return try JSONSerialization.data(withJSONObject: object)
    }

    private static func editGeometry(_ object: inout [String: Any], at index: Int, _ edit: (inout [String: Any]) -> Void) {
        guard var features = object["features"] as? [[String: Any]], var geometry = features[index]["geometry"] as? [String: Any]
        else { return }
        edit(&geometry)
        features[index]["geometry"] = geometry
        object["features"] = features
    }

    private static func editFirstFeature(_ object: inout [String: Any], _ edit: (inout [String: Any]) -> Void) {
        guard var features = object["features"] as? [[String: Any]], var properties = features.first?["properties"] as? [String: Any]
        else { return }
        edit(&properties)
        features[0]["properties"] = properties
        object["features"] = features
    }
}

/// Answers requests in order with the given responses and records them.
private final class StubTransport: @unchecked Sendable {
    enum Reply {
        case response(Int, Data, etag: String?)
        case failure(Error)
    }

    private let lock = NSLock()
    private var replies: [Reply]
    private var recorded: [URLRequest] = []

    init(_ replies: [Reply]) {
        self.replies = replies
    }

    var requests: [URLRequest] {
        lock.withLock { recorded }
    }

    func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let reply: Reply? = lock.withLock {
            recorded.append(request)
            return replies.isEmpty ? nil : replies.removeFirst()
        }
        switch reply {
        case nil:
            throw URLError(.notConnectedToInternet)
        case .failure(let error):
            throw error
        case .response(let status, let data, let etag):
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: status,
                httpVersion: "HTTP/1.1",
                headerFields: etag.map { ["ETag": $0] } ?? [:]
            )!
            return (data, response)
        }
    }
}
