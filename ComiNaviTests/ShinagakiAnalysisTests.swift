import UIKit
import XCTest

@testable import ComiNavi

/// The items read from item list pictures: decoding, what is safe to show,
/// the store with its files, and the rows in circle details.
final class ShinagakiAnalysisTests: XCTestCase {
    private var directory: URL!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory
            .appending(path: "ShinagakiAnalysisTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: C108 records (as the service answered on 2026-12-24)

    func testEveryC108RecordDecodesWithoutLosingAnItem() throws {
        let records = try c108Records()
        XCTAssertEqual(records.count, 6)
        for record in records {
            let raw = try XCTUnwrap(record["analysis"] as? [String: Any])
            let response = try decode(record)
            let analysis = try XCTUnwrap(response.analysis, response.postID)
            XCTAssertEqual(analysis.malformedCount, 0, response.postID)
            XCTAssertEqual(analysis.products.count, (raw["products"] as? [Any])?.count, response.postID)
            XCTAssertEqual(analysis.offers.count, (raw["offers"] as? [Any])?.count, response.postID)
            XCTAssertNotNil(ShinagakiItemList(analysis), response.postID)
        }
    }

    func testC108SetFollowsItsMainItemAndNamesItsContents() throws {
        let list = try c108List("2085668269567136148")
        let book = try XCTUnwrap(list.items.first)
        XCTAssertEqual(book.name, "Moru Affection!!!!")
        XCTAssertEqual(book.priceJPY, 2000)
        XCTAssertTrue(book.isNew)
        XCTAssertEqual(book.bonuses.map(\.name), ["限定PiPiPi CARD（PiPiCA）"])

        let set = list.items[1]
        XCTAssertEqual(set.name, "新刊セット")
        XCTAssertEqual(set.priceJPY, 10000)
        XCTAssertEqual(set.contents.count, 6)
        XCTAssertEqual(set.bonuses, [.init(name: "限定PiPiPi CARD（PiPiCA）", quantity: 2)])

        // The goods that only the set names have no row of their own.
        XCTAssertFalse(list.items.contains { $0.name == "PiPiPi デスクマット" })
        XCTAssertEqual(list.items.count, 8)
        XCTAssertFalse(list.omitsUnclearItems)
    }

    func testC108UnclearItemIsLeftOutAndSaidSo() throws {
        let list = try c108List("2087561097578717568")
        XCTAssertFalse(list.items.contains { $0.name == "生徒片思い中" })
        XCTAssertTrue(list.omitsUnclearItems)
    }

    func testC108UnclearBonusIsNotNamed() throws {
        let list = try c108List("2086424610111897992")
        let content = try XCTUnwrap(list.items.first { $0.name == "星野星アクキー付き ケモ耳パッチDLC" })
        XCTAssertEqual(content.priceJPY, 1000)
        XCTAssertTrue(content.bonuses.isEmpty)
        XCTAssertTrue(list.omitsUnclearItems)
    }

    func testC108SetReadTwiceIsOneRow() throws {
        let list = try c108List("2086796761071558866")
        XCTAssertEqual(list.items.filter { $0.name == "アクリルスタンド＋チェキセット" }.map(\.priceJPY), [2200])
        XCTAssertEqual(list.items.filter { $0.name == "ミニアクリルブロックセット" }.map(\.priceJPY), [1800])
        XCTAssertEqual(list.items.count, 14)
    }

    func testC108ItemThatIsAlsoGivenAwayKeepsItsPrice() throws {
        let list = try c108List("2087155383668453757")
        let copyBook = try XCTUnwrap(list.items.first { $0.name == "ウマ娘のコピー本" })
        XCTAssertEqual(copyBook.priceJPY, 100)
        XCTAssertFalse(copyBook.isBonus)
        XCTAssertEqual(list.items.count, 6)
    }

    // MARK: Decoding

    func testUnknownKeysAndValuesPass() throws {
        let response = try decode(answer(
            products: [product("a", price: 500, extra: [
                "releaseStatus": "preorder", "category": "hologram", "availability": "lottery", "rating": ["x": 1],
            ])],
            offers: [["name": "3点", "type": "subscription", "priceJPY": 900, "confidence": 0.9, "contents": [
                content("a", "main"), content("a", "mystery"),
            ]]],
            extra: ["verdict": "poster", "palette": [1, 2]]
        ))
        let list = try XCTUnwrap(response.analysis.flatMap(ShinagakiItemList.init))
        XCTAssertEqual(list.items.map(\.name), ["a", "3点"])
        XCTAssertEqual(list.items.map(\.priceJPY), [500, 900])
        XCTAssertFalse(list.items[0].isNew)
    }

    func testOneMalformedItemDoesNotLoseTheList() throws {
        let list = try XCTUnwrap(self.list(products: [
            product("a", price: 500),
            ["name": "no id", "confidence": 0.9],
            product("b", price: -100),
            ["id": "c", "name": "price in words", "priceJPY": "500", "confidence": 0.9],
        ]))
        XCTAssertEqual(list.items.map(\.name), ["a"])
        XCTAssertTrue(list.omitsUnclearItems)
    }

    func testRevisionNoneHasNoAnalysis() throws {
        let response = try decode(["eventNumber": 109, "postID": "1", "revision": "none"])
        XCTAssertEqual(response.revision, "none")
        XCTAssertNil(response.analysis)
    }

    // MARK: What is shown

    func testUnusableOrUncertainAnalysisHasNoList() throws {
        let products = [product("a", price: 500)]
        XCTAssertNotNil(try list(products: products))
        XCTAssertNil(try list(products: products, extra: ["usable": false]))
        XCTAssertNil(try list(products: products, extra: ["confidence": 0.74]))
        XCTAssertNil(try list(products: [product("a", price: 500, extra: ["confidence": 0.5])]))
        XCTAssertNil(try list(products: []))
    }

    func testSetWithAnUnclearItemDoesNotListItsContents() throws {
        let list = try XCTUnwrap(self.list(
            products: [product("a", price: 500), product("b", extra: ["confidence": 0.4]), product("c")],
            offers: [offer("Set A", "bundle", price: 900, contents: [
                content("a", "main"), content("b", "included"), content("c", "included"),
            ])]
        ))
        XCTAssertEqual(list.items.map(\.name), ["a", "Set A", "c"])
        XCTAssertEqual(list.items[1].contents, [])
        XCTAssertTrue(list.omitsUnclearItems)
    }

    func testChoiceNamesNoContents() throws {
        let list = try XCTUnwrap(self.list(
            products: [product("a", price: 300), product("b", price: 300)],
            offers: [offer("Any 2", "choose_n", price: 500, contents: [content("a", "main"), content("b", "main")])]
        ))
        XCTAssertEqual(list.items.map(\.name), ["a", "Any 2", "b"])
        XCTAssertEqual(list.items[1].contents, [])
        XCTAssertFalse(list.omitsUnclearItems)
    }

    func testTwoPricesForOneItemShowNeither() throws {
        let list = try XCTUnwrap(self.list(
            products: [product("a", price: 500)],
            offers: [offer("a", "single", price: 700, contents: [content("a", "main")])]
        ))
        XCTAssertEqual(list.items.map(\.priceJPY), [nil])
    }

    func testAnUncertainPriceDoesNotComeBackWithTheNextOffer() throws {
        let second = offer("a", "single", price: 700, contents: [content("a", "main")])
        let list = try XCTUnwrap(self.list(products: [product("a", price: 500)], offers: [second, second]))
        XCTAssertEqual(list.items.map(\.priceJPY), [nil])
    }

    /// As in post 2087517392851382382: one draw costs 1,500 yen, and only
    /// the last one gets the special prize.
    func testDrawIsNotThePriceOfWhatItCanGive() throws {
        for price in [nil, 1500] {
            let list = try XCTUnwrap(self.list(
                products: [product("Photo", price: price), product("Last prize")],
                offers: [offer("Lottery", "random", price: 1500, contents: [
                    content("Photo", "main"), content("Last prize", "bonus"),
                ])]
            ))
            XCTAssertEqual(list.items.map(\.name), ["Photo", "Lottery"])
            XCTAssertEqual(list.items.map(\.priceJPY), [nil, 1500])
            XCTAssertEqual(list.items.map(\.isRandom), [false, true])
            XCTAssertEqual(list.items.flatMap(\.bonuses), [])
        }
    }

    /// As in post 2130935850498408922: the draw is only called "Random".
    func testWhatADrawGivesKeepsItsRowWhenASetNamesItToo() throws {
        let list = try XCTUnwrap(self.list(
            products: [product("Book", price: 500), product("Card")],
            offers: [
                offer("Set", "bundle", price: 600, contents: [content("Book", "main"), content("Card", "included")]),
                offer("Random", "random", price: 100, contents: [content("Card", "main")]),
            ]
        ))
        XCTAssertEqual(list.items.map(\.name), ["Book", "Set", "Card", "Random"])
        XCTAssertEqual(list.items.map(\.priceJPY), [500, 600, nil, 100])
    }

    /// As in post 2129436913945944418: any two books, with a gift.
    func testChoiceOfOptionalItemsWithABonusHasARow() throws {
        let list = try XCTUnwrap(self.list(
            products: [product("a", price: 5000), product("b", price: 5000), product("Card")],
            offers: [offer("Any 2", "choose_n", price: 8000, contents: [
                content("a", "optional"), content("b", "optional"), content("Card", "bonus"),
            ])]
        ))
        let choice = try XCTUnwrap(list.items.first { $0.name == "Any 2" })
        XCTAssertEqual(choice.priceJPY, 8000)
        XCTAssertEqual(choice.bonuses.map(\.name), ["Card"])
    }

    func testDrawThatRepeatsTheItemsNameIsOneRow() throws {
        let list = try XCTUnwrap(self.list(
            products: [product("ポスター（全3種）", extra: ["releaseStatus": "new"])],
            offers: [offer("ポスター(全3種) 抽選", "random", price: 300, contents: [content("ポスター（全3種）", "main")])]
        ))
        XCTAssertEqual(list.items, [.init(name: "ポスター(全3種) 抽選", priceJPY: 300, isNew: true, isRandom: true)])
    }

    func testPriceOfASetIsNotThePriceOfItsItem() throws {
        // A set that has the item's name, and one with more pieces of it.
        for (name, contents) in [
            ("Book", [content("Book", "main"), content("Stand", "included")]),
            ("Book, set of 5", [content("Book", "main")]),
            ("Book and old book", [content("Book", "main"), content("Old book", "optional")]),
        ] {
            for price in [nil, 500] {
                let list = try XCTUnwrap(self.list(
                    products: [product("Book", price: price), product("Stand", price: 800), product("Old book", price: 400)],
                    offers: [offer(name, "bundle", price: 1500, contents: contents)]
                ))
                XCTAssertEqual(list.items.first { $0.priceJPY == 1500 }?.name, name)
                XCTAssertEqual(list.items.filter { $0.priceJPY == 1500 }.count, 1)
                XCTAssertEqual(list.items.contains { $0.name == "Book" && $0.priceJPY == 500 }, price != nil, name)
            }
        }
    }

    func testSetWithAnOptionalPartNamesNoContents() throws {
        let list = try XCTUnwrap(self.list(
            products: [product("a", price: 500), product("b"), product("c")],
            offers: [offer("Set", "bundle", price: 900, contents: [
                content("a", "main"), content("b", "included"), content("c", "optional"),
            ])]
        ))
        XCTAssertEqual(list.items.map(\.name), ["a", "Set", "b", "c"])
        XCTAssertEqual(list.items[1].contents, [])
    }

    func testAPriceOnAConditionIsNotThePriceForEverybody() throws {
        let condition = ["condition": "the model's remark"]
        let second = offer("From the second copy", "other", price: 1000, contents: [content("a", "main")])
        let list = try XCTUnwrap(self.list(products: [product("a")], offers: [second.merging(condition) { $1 }]))
        XCTAssertEqual(list.items.map(\.name), ["a", "From the second copy"])
        XCTAssertEqual(list.items.map(\.priceJPY), [nil, 1000])

        for type in ["single", "other"] {
            let free = offer("a", type, price: 0, contents: [content("a", "main")])
            let forAll = try XCTUnwrap(self.list(products: [product("a", price: 0)], offers: [free]))
            XCTAssertEqual(forAll.items.map(\.priceJPY), [0])
            let forSome = try XCTUnwrap(self.list(products: [product("a", price: 0)], offers: [free.merging(condition) { $1 }]))
            XCTAssertEqual(forSome.items.map(\.priceJPY), [nil])
        }
    }

    func testBonusIsNotCalledFree() throws {
        let list = try XCTUnwrap(self.list(
            products: [product("a", price: 500), product("paper", price: 0)],
            offers: [offer("For buyers", "other", price: 0, contents: [content("paper", "bonus")])]
        ))
        XCTAssertEqual(list.items.map(\.isBonus), [false, true])
    }

    // MARK: Store

    func testListIsStoredAndShownOffline() async throws {
        let service = StubService([.answer(try body(postID: "7", name: "a"), etag: "\"1\"")])
        let shown = await store(service).currentList(eventNumber: 109, postID: "7")
        XCTAssertEqual(shown?.items.map(\.name), ["a"])
        XCTAssertEqual(service.requests.map(\.allowsExpensiveNetworkAccess), [true], "an open page may use mobile data")

        let offline = store(StubService([.failure]), clock: Clock(at: 10_000))
        let stored = await offline.storedLists(eventNumber: 109, postIDs: ["7", "8"])
        XCTAssertEqual(stored, ["7": try XCTUnwrap(shown)])
        let after = await offline.currentList(eventNumber: 109, postID: "7")
        XCTAssertEqual(after, shown)
        let otherEvent = await offline.storedLists(eventNumber: 108, postIDs: ["7"])
        XCTAssertEqual(otherEvent, [:])
    }

    @MainActor
    func testPlanMenuShowsAllStoredItemsBeforeRefreshingAndKeepsPostOrder() async throws {
        let seed = store(StubService([
            .answer(try body(postID: "7", name: "Book"), etag: nil),
            .answer(try body(postID: "8", name: "Print"), etag: nil),
            .answer(try body(postID: "9", name: "Print"), etag: nil),
        ]))
        let ids = ["7", "8", "9"]
        await seed.storeAhead(eventNumber: 109, postIDs: ids, limit: 3)
        let service = StubService([
            .answer(try body(postID: "7", name: "Art book"), etag: nil),
            .failure, .notModified,
        ])
        var frames: [[String]] = []
        let stale = store(service, clock: Clock(at: 10_000))
        await SharedPlanItemMenu.load(eventNumber: 109, postIDs: ids, store: stale) { items in
            if frames.isEmpty { XCTAssertTrue(service.requests.isEmpty) }
            frames.append(items.map(\.planName))
        }
        XCTAssertEqual(frames, [["Book", "Print"], ["Art book", "Print"]])
        XCTAssertEqual(service.requests.count, 3)
    }

    func testFreshAnswerIsNotAskedForAgainAndAnOldOneSendsItsETag() async throws {
        let service = StubService([
            .answer(try body(postID: "7", name: "a"), etag: "\"1\""),
            .notModified,
            .answer(try body(postID: "7", name: "b"), etag: "\"2\""),
        ])
        let clock = Clock(at: 1_000)
        let store = store(service, clock: clock)
        _ = await store.currentList(eventNumber: 109, postID: "7")
        _ = await store.currentList(eventNumber: 109, postID: "7")
        XCTAssertEqual(service.requests.count, 1)

        clock.advance(by: ShinagakiAnalysisStore.freshInterval)
        let same = await store.currentList(eventNumber: 109, postID: "7")
        XCTAssertEqual(same?.items.map(\.name), ["a"])
        XCTAssertEqual(service.requests.last?.value(forHTTPHeaderField: "If-None-Match"), "\"1\"")
        XCTAssertEqual(service.requests.last?.url?.path(), "/api/v2/events/109/posts/7/shinagaki-analysis")

        clock.advance(by: ShinagakiAnalysisStore.freshInterval)
        let next = await store.currentList(eventNumber: 109, postID: "7")
        XCTAssertEqual(next?.items.map(\.name), ["b"])
        XCTAssertEqual(service.requests.count, 3)
        XCTAssertEqual(try files().count, 1, "a new revision replaces the old one")
    }

    func testFailureKeepsTheListAndWaits() async throws {
        let service = StubService([
            .answer(try body(postID: "7", name: "a"), etag: nil),
            .status(503),
            .answer(Data("<html>".utf8), etag: nil),
            .answer(try body(postID: "8", name: "another post"), etag: nil),
        ])
        let clock = Clock(at: 1_000)
        let store = store(service, clock: clock)
        _ = await store.currentList(eventNumber: 109, postID: "7")
        clock.advance(by: ShinagakiAnalysisStore.freshInterval)
        for requests in 2...4 {
            for _ in 0 ..< 3 {
                let list = await store.currentList(eventNumber: 109, postID: "7")
                XCTAssertEqual(list?.items.map(\.name), ["a"])
            }
            XCTAssertEqual(service.requests.count, requests)
            clock.advance(by: ShinagakiAnalysisStore.retryInterval)
        }
    }

    func testWithdrawnAnalysisRemovesTheStoredList() async throws {
        let service = StubService([
            .answer(try body(postID: "7", name: "a"), etag: nil),
            .answer(Data(#"{"eventNumber":109,"postID":"7","revision":"none"}"#.utf8), etag: nil),
        ])
        let clock = Clock(at: 1_000)
        let store = store(service, clock: clock)
        _ = await store.currentList(eventNumber: 109, postID: "7")
        XCTAssertEqual(try files().count, 1)
        clock.advance(by: ShinagakiAnalysisStore.freshInterval)
        let list = await store.currentList(eventNumber: 109, postID: "7")
        XCTAssertNil(list)
        XCTAssertEqual(try files(), [])
    }

    func testOldestFilesGoOverTheLimit() async throws {
        let service = StubService(try (1...4).map { .answer(try body(postID: "\($0)", name: "a"), etag: nil) })
        let store = store(service, fileLimit: 3)
        for post in 1...4 {
            _ = await store.currentList(eventNumber: 109, postID: "\(post)")
            // Distinct dates: files written within one tick have no order.
            try? FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSince1970: TimeInterval(post))],
                ofItemAtPath: directory.appending(path: "109-\(post).json").path(percentEncoded: false)
            )
        }
        XCTAssertEqual(try files(), ["109-2.json", "109-3.json", "109-4.json"])
    }

    func testAPostIDThatIsNotANumberSendsNothing() async {
        let service = StubService([])
        let store = store(service)
        for postID in ["", "0", "../1", "1/2", "abc", String(repeating: "1", count: 25)] {
            let list = await store.currentList(eventNumber: 109, postID: postID)
            XCTAssertNil(list)
        }
        XCTAssertEqual(service.requests.count, 0)
    }

    func testCallersShareARequestThatOutlivesACancelledView() async throws {
        let service = StubService([.answer(try body(postID: "7", name: "a"), etag: nil)], holdsAnswers: true)
        let store = store(service)
        let view = Task { await store.currentList(eventNumber: 109, postID: "7") }
        await service.waitForRequest()
        view.cancel()
        let other = Task { await store.currentList(eventNumber: 109, postID: "7") }
        service.release()
        let list = await other.value
        _ = await view.value
        XCTAssertEqual(list?.items.map(\.name), ["a"])
        XCTAssertEqual(service.requests.count, 1)
        XCTAssertEqual(try files(), ["109-7.json"])
    }

    // MARK: Favorites ahead of the visit

    func testStoreAheadAsksOnlyForWhatIsMissingUpToTheLimit() async throws {
        let service = StubService(try [1, 2, 3].map { .answer(try body(postID: "\($0)", name: "a"), etag: nil) })
        let clock = Clock(at: 1_000)
        let store = store(service, clock: clock)
        await store.storeAhead(eventNumber: 109, postIDs: ["1", "2", "3"], limit: 2)
        XCTAssertEqual(try files(), ["109-1.json", "109-2.json"])
        clock.advance(by: ShinagakiAnalysisStore.freshInterval)
        await store.storeAhead(eventNumber: 109, postIDs: ["1", "2", "3"], limit: 2)
        XCTAssertEqual(service.requests.count, 3)
        XCTAssertFalse(service.requests.contains { $0.allowsExpensiveNetworkAccess || $0.allowsConstrainedNetworkAccess })
        XCTAssertEqual(try files(), ["109-1.json", "109-2.json", "109-3.json"])
    }

    func testStoreAheadStopsAtAFailureAndBeforeTheFirstImport() async throws {
        let failing = StubService([.status(503)])
        let isDone = await store(failing).storeAhead(eventNumber: 109, postIDs: ["1", "2", "3"], limit: 9)
        XCTAssertFalse(isDone, "the next return to the app tries again")
        XCTAssertEqual(failing.requests.count, 1)

        let empty = StubService([.answer(Data(#"{"eventNumber":109,"postID":"1","revision":"none"}"#.utf8), etag: nil)])
        await store(empty).storeAhead(eventNumber: 109, postIDs: ["1", "2", "3"], limit: 9)
        XCTAssertEqual(empty.requests.count, 1)
    }

    /// The request for a favorite refuses mobile data; the open page asks
    /// again without that limit.
    func testOpenPageAsksAgainAfterAFailedRequestAhead() async throws {
        let service = StubService(
            [.failure, .answer(try body(postID: "7", name: "a"), etag: nil)],
            holdsAnswers: true
        )
        let store = store(service)
        let ahead = Task { await store.storeAhead(eventNumber: 109, postIDs: ["7"], limit: 9) }
        await service.waitForRequest()
        let page = Task { await store.currentList(eventNumber: 109, postID: "7") }
        service.release()
        let list = await page.value
        let isDone = await ahead.value
        XCTAssertFalse(isDone)
        XCTAssertEqual(list?.items.map(\.name), ["a"])
        XCTAssertEqual(service.requests.map(\.allowsExpensiveNetworkAccess), [false, true])
    }

    @MainActor
    func testFavoritesAreStoredAtMostOnceInAnInterval() {
        let last = Date(timeIntervalSince1970: 10_000)
        XCTAssertTrue(FavoriteItemLists.isDue(lastRun: nil, now: last))
        XCTAssertFalse(FavoriteItemLists.isDue(lastRun: last, now: last.addingTimeInterval(FavoriteItemLists.runInterval - 1)))
        XCTAssertTrue(FavoriteItemLists.isDue(lastRun: last, now: last.addingTimeInterval(FavoriteItemLists.runInterval)))
        XCTAssertTrue(FavoriteItemLists.isDue(lastRun: last, now: last.addingTimeInterval(-60)))
    }

    // MARK: Rows

    @MainActor
    func testRowReadsAsOneElement() throws {
        let list = try XCTUnwrap(self.list(
            products: [product("Book", price: 1500, extra: ["releaseStatus": "new"]), product("Stand"), product("Card")],
            offers: [offer("Full set", "complete_set", price: 3000, contents: [
                content("Book", "main"), content("Stand", "included", quantity: 2), content("Card", "bonus"),
            ])]
        ))
        let view = CircleItemListView(list: list, postID: "7")
        let labels = view.descendants.filter { $0.isAccessibilityElement && !($0 is UILabel) }.compactMap(\.accessibilityLabel)
        XCTAssertEqual(labels.first, "Book, New, ¥1,500")
        XCTAssertEqual(labels.dropFirst().first, "Full set, ¥3,000, Includes: Book + Stand\u{00A0}×2, Bonus: Card")
    }

    /// The list can miss items without a sign of it in the label, so the
    /// note says so under every list.
    @MainActor
    func testEveryListSaysThatItCanBeWrongOrIncomplete() throws {
        let always = "Read automatically from the picture. It may contain mistakes or miss items. If in doubt, go by the picture."
        let clear = product("a", price: 500)
        let unclear = product("b", price: 500, extra: ["confidence": 0.5])
        for (products, note) in [
            ([clear], always),
            ([clear, unclear], always + "\nItems that were hard to read are not listed."),
        ] {
            let view = CircleItemListView(list: try XCTUnwrap(self.list(products: products)), postID: "7")
            let label = view.descendants.first { $0.accessibilityIdentifier == "shinagaki-items-note-7" } as? UILabel
            XCTAssertEqual(label?.text, note)
        }
    }

    @MainActor
    func testQuickAddFollowsPlanAvailabilityAndSkipsUnpricedBonuses() throws {
        let list = try XCTUnwrap(self.list(products: [
            product("Book", price: 1500),
            product("Card", extra: ["category": "bonus"]),
            product("Paper", price: 0),
        ]))
        let view = CircleItemListView(list: list, postID: "7")
        func buttons() -> [UIButton] {
            view.descendants.compactMap { $0 as? UIButton }.filter {
                $0.accessibilityIdentifier?.hasPrefix("shinagaki-plan-") == true
            }
        }
        XCTAssertTrue(buttons().isEmpty)
        var signIns = 0
        let plan = CircleItemPlan(availability: .signedOut) { signIns += 1 }
        view.update(plan: plan)
        view.update(plan: plan)
        let (window, _) = page(view)
        XCTAssertEqual(buttons().map(\.accessibilityValue), ["Book", "Paper"])
        for size in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
            window.traitOverrides.preferredContentSizeCategory = size
            window.layoutIfNeeded()
            for button in buttons() {
                XCTAssertGreaterThanOrEqual(button.bounds.width, 44)
                XCTAssertGreaterThanOrEqual(button.bounds.height, 44)
            }
        }
        buttons().first?.sendActions(for: .primaryActionTriggered)
        XCTAssertEqual(signIns, 1)
        view.update(plan: CircleItemPlan(availability: .hidden) { XCTFail() })
        XCTAssertTrue(buttons().isEmpty)
    }

    @MainActor
    func testLongListIsFoldedAndAShortOneIsNot() throws {
        for (count, visible) in [(10, 10), (11, 8), (30, 8)] {
            let list = try XCTUnwrap(self.list(products: (0 ..< count).map { product("i\($0)", price: 100) }))
            let view = CircleItemListView(list: list, postID: "7")
            let rows = view.descendants.filter { !($0 is UILabel) && $0.accessibilityLabel?.hasPrefix("i") == true }
            XCTAssertEqual(rows.count, count)
            XCTAssertEqual(rows.filter { !$0.isHiddenInList }.count, visible)
        }
    }

    /// A list that arrives for a card above the visible part of the page
    /// adds its height without moving what the person reads.
    @MainActor
    func testLateListAboveTheScreenDoesNotMoveThePage() throws {
        try assertLateListDoesNotMoveThePage(textSize: .large)
        try assertLateListDoesNotMoveThePage(textSize: .accessibilityExtraExtraExtraLarge)
    }

    @MainActor
    private func assertLateListDoesNotMoveThePage(textSize: UIContentSizeCategory) throws {
        let section = CircleShinagakiSectionView()
        let posts = ["1", "2", "3"].map(post)
        section.update(posts: posts, itemLists: [:])
        let (window, scroll) = page(section, textSize: textSize)

        let last = try XCTUnwrap(section.descendants.first { $0.accessibilityIdentifier == "shinagaki-post-text-3" })
        scroll.contentOffset.y = scroll.contentSize.height - scroll.bounds.height
        window.layoutIfNeeded()
        let height = scroll.contentSize.height
        let position = last.convert(CGPoint.zero, to: window).y

        let list = try XCTUnwrap(self.list(products: [product("a", price: 500), product("b", price: 300)]))
        section.update(posts: posts, itemLists: ["1": list])
        window.layoutIfNeeded()
        XCTAssertTrue(section.descendants.contains { $0.accessibilityIdentifier == "shinagaki-items-1" })
        XCTAssertGreaterThan(scroll.contentSize.height, height)
        XCTAssertEqual(last.convert(CGPoint.zero, to: window).y, position, accuracy: 1)
        XCTAssertNotNil(last.window, "the cards stay")

        section.update(posts: posts, itemLists: [:])
        window.layoutIfNeeded()
        XCTAssertEqual(scroll.contentSize.height, height, accuracy: 1)
        XCTAssertEqual(last.convert(CGPoint.zero, to: window).y, position, accuracy: 1)
    }

    /// A price never shows without the picture it is from.
    @MainActor
    func testPostWithoutAPictureShowsNoList() throws {
        let section = CircleShinagakiSectionView()
        let list = try XCTUnwrap(self.list(products: [product("a", price: 500)]))
        section.update(posts: [post("1", media: []), post("2")], itemLists: ["1": list, "2": list])
        let shown = section.descendants.compactMap(\.accessibilityIdentifier).filter { $0.hasPrefix("shinagaki-items-") }
        XCTAssertEqual(Set(shown), ["shinagaki-items-2", "shinagaki-items-expand-2", "shinagaki-items-note-2"])
    }

    /// Show less takes rows away above the button, which stays in its place.
    @MainActor
    func testFoldingALongListKeepsTheButtonInPlace() throws {
        let section = CircleShinagakiSectionView()
        let list = try XCTUnwrap(self.list(products: (1 ... 30).map { product("i\($0)", price: $0 * 100) }))
        section.update(posts: ["1"].map(post), itemLists: ["1": list])
        let (window, scroll) = page(section)
        let toggle = try XCTUnwrap(
            section.descendants.first { $0.accessibilityIdentifier == "shinagaki-items-expand-1" } as? UIControl
        )
        let folded = scroll.contentSize.height

        toggle.sendActions(for: .touchUpInside)
        window.layoutIfNeeded()
        XCTAssertGreaterThan(scroll.contentSize.height, folded + 300)

        scroll.contentOffset.y = toggle.convert(CGPoint.zero, to: scroll).y - 150
        window.layoutIfNeeded()
        toggle.sendActions(for: .touchUpInside)
        window.layoutIfNeeded()
        XCTAssertEqual(scroll.contentSize.height, folded, accuracy: 1)
        XCTAssertEqual(toggle.convert(CGPoint.zero, to: window).y, 150, accuracy: 1)
    }

    /// The text size can change while a circle is open. The link to X then
    /// looks as on a page that opens at that size: the arrow stands on the
    /// title's first line, and the title on the line of the date.
    @MainActor
    func testLinkToXFollowsTheTextSize() throws {
        let post = post("1", createdAt: Date(timeIntervalSince1970: 1_719_890_000))
        func opened(at size: UIContentSizeCategory) -> (window: UIWindow, section: UIView) {
            let section = CircleShinagakiSectionView()
            section.update(posts: [post], itemLists: [:])
            return (page(section, textSize: size).window, section)
        }
        func footer(_ section: UIView) throws -> UIView {
            try XCTUnwrap(section.descendants.first { $0 is ShinagakiPostFooter })
        }
        func frames(_ section: UIView) throws -> [CGRect] {
            let footer = try footer(section)
            let parts = footer.descendants.filter { $0 is UILabel || $0 is UIImageView }
            XCTAssertEqual(parts.count, 3, "date, arrow, title")
            return parts.map { $0.convert($0.bounds, to: footer) }
        }

        var heights: [CGFloat] = []
        let (window, section) = opened(at: .large)
        for size in [UIContentSizeCategory.accessibilityExtraExtraExtraLarge, .large, .extraSmall, .extraLarge] {
            window.traitOverrides.preferredContentSizeCategory = size
            window.layoutIfNeeded()
            let fresh = opened(at: size)
            for (changed, expected) in try zip(frames(section), frames(fresh.section)) {
                XCTAssertEqual(changed.minY, expected.minY, accuracy: 0.5, size.rawValue)
                XCTAssertEqual(changed.height, expected.height, accuracy: 0.5, size.rawValue)
            }
            let height = try footer(section).bounds.height
            XCTAssertEqual(height, try footer(fresh.section).bounds.height, accuracy: 0.5, size.rawValue)
            heights.append(height)
            _ = fresh.window
        }
        // The sizes differ enough to show a footer that keeps an old height.
        XCTAssertGreaterThan(heights[0], heights[1] + 10)
    }

    /// The title of the link breaks only when it is wider than the page.
    /// Beside a date that is a little narrower than the link, it once got
    /// half of the width and broke although the row had room (#362).
    @MainActor
    func testLinkToXStaysOnOneLine() {
        let words = "Open the item list of this post on X"
        for count in stride(from: 4, through: words.count, by: 2) {
            let title = String(words.prefix(count))
            let link = UITertiaryLinkButton(title: title, icon: "arrow.up.right")
            let whole = link.sizeThatFits(CGSize(width: CGFloat.greatestFiniteMagnitude, height: 0))
            let footer = ShinagakiPostFooter(date: Date(timeIntervalSince1970: 1_719_890_000), link: link)
            var arrangements: Set<Bool> = []
            for width in stride(from: whole.width.rounded(.up) + 1, through: 600, by: 1) {
                footer.frame = CGRect(x: 0, y: 0, width: width, height: 100)
                footer.layoutIfNeeded()
                XCTAssertEqual(link.frame.height, whole.height, accuracy: 0.5, "\(title) at \(width)")
                XCTAssertLessThanOrEqual(link.frame.maxX, width + 0.5, "\(title) at \(width)")
                arrangements.insert(link.frame.minX > 0.5)
            }
            XCTAssertEqual(arrangements, [true, false], "\(title): beside the date and under it")
        }
    }

    // MARK: Helpers

    /// The section in a scrolling page of 390 × 300 pt.
    @MainActor
    private func page(
        _ section: UIView,
        textSize: UIContentSizeCategory = .large
    ) -> (window: UIWindow, scroll: UIScrollView) {
        let scroll = UIScrollView(frame: CGRect(x: 0, y: 0, width: 390, height: 300))
        section.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(section)
        NSLayoutConstraint.activate([
            section.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            section.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            section.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            section.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            section.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
        ])
        let window = UIWindow(frame: scroll.frame)
        window.traitOverrides.preferredContentSizeCategory = textSize
        window.addSubview(scroll)
        window.isHidden = false
        window.layoutIfNeeded()
        return (window, scroll)
    }

    private func post(_ id: String) -> CatalogShinagakiPost {
        post(id, media: [CatalogShinagakiMedia(kind: .photo, url: URL(filePath: "/no-picture.jpg"), previewURL: nil)])
    }

    private func post(_ id: String, media: [CatalogShinagakiMedia]) -> CatalogShinagakiPost {
        post(id, media: media, createdAt: nil)
    }

    private func post(
        _ id: String,
        media: [CatalogShinagakiMedia] = [],
        createdAt: Date?
    ) -> CatalogShinagakiPost {
        CatalogShinagakiPost(
            id: id,
            postURL: URL(string: "https://x.com/circle/status/\(id)")!,
            text: "One\nTwo\nThree",
            createdAt: createdAt,
            authorHandle: "circle",
            authorName: nil,
            authorBio: nil,
            authorProfileImageURL: nil,
            media: media,
            tags: [],
            postConfidence: .high,
            placementConfidence: .high,
            matchScore: 100,
            matchReasons: []
        )
    }

    private func c108Records() throws -> [[String: Any]] {
        let bundle = Bundle(for: Self.self)
        let name = "shinagaki-analyses-c108-v1"
        let url = try XCTUnwrap(
            bundle.url(forResource: name, withExtension: "json")
                ?? bundle.url(forResource: name, withExtension: "json", subdirectory: "Fixtures")
        )
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String: Any]])
    }

    private func c108List(_ postID: String) throws -> ShinagakiItemList {
        let record = try XCTUnwrap(c108Records().first { $0["postID"] as? String == postID })
        return try XCTUnwrap(decode(record).analysis.flatMap(ShinagakiItemList.init))
    }

    private func decode(_ object: [String: Any]) throws -> ShinagakiAnalysisResponse {
        try JSONDecoder().decode(ShinagakiAnalysisResponse.self, from: JSONSerialization.data(withJSONObject: object))
    }

    private func list(
        products: [[String: Any]],
        offers: [[String: Any]] = [],
        extra: [String: Any] = [:]
    ) throws -> ShinagakiItemList? {
        try decode(answer(products: products, offers: offers, extra: extra)).analysis.flatMap(ShinagakiItemList.init)
    }

    private func answer(
        postID: String = "7",
        products: [[String: Any]],
        offers: [[String: Any]] = [],
        extra: [String: Any] = [:]
    ) -> [String: Any] {
        let analysis: [String: Any] = ["usable": true, "confidence": 0.9, "products": products, "offers": offers]
        return [
            "eventNumber": 109, "postID": postID, "revision": String(repeating: "a", count: 64),
            "analysis": analysis.merging(extra) { $1 },
        ]
    }

    private func body(postID: String, name: String) throws -> Data {
        try JSONSerialization.data(withJSONObject: answer(postID: postID, products: [product(name, price: 500)]))
    }

    /// A product whose name is its ID.
    private func product(_ id: String, price: Int? = nil, extra: [String: Any] = [:]) -> [String: Any] {
        var product: [String: Any] = ["id": id, "name": id, "confidence": 0.9]
        product["priceJPY"] = price
        return product.merging(extra) { $1 }
    }

    private func offer(_ name: String, _ type: String, price: Int, contents: [[String: Any]]) -> [String: Any] {
        ["name": name, "type": type, "priceJPY": price, "confidence": 0.9, "contents": contents]
    }

    private func content(_ productID: String, _ role: String, quantity: Int = 1) -> [String: Any] {
        ["productID": productID, "quantity": quantity, "role": role]
    }

    private func store(
        _ service: StubService,
        clock: Clock = Clock(at: 1_000),
        fileLimit: Int = 100
    ) -> ShinagakiAnalysisStore {
        ShinagakiAnalysisStore(
            origin: URL(string: "https://service.test")!,
            directory: directory,
            transport: { try await service.respond(to: $0) },
            fileLimit: fileLimit,
            now: { clock.now }
        )
    }

    private func files() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false)).sorted()
    }
}

private final class Clock: @unchecked Sendable {
    private let lock = NSLock()
    private var seconds: TimeInterval

    init(at seconds: TimeInterval) { self.seconds = seconds }

    var now: Date { lock.withLock { Date(timeIntervalSince1970: seconds) } }

    func advance(by interval: TimeInterval) { lock.withLock { seconds += interval } }
}

/// Answers requests in order; with `holdsAnswers`, only after `release`.
private final class StubService: @unchecked Sendable {
    enum Answer {
        case answer(Data, etag: String?)
        case notModified
        case status(Int)
        case failure
    }

    private let lock = NSLock()
    private var answers: [Answer]
    private var received: [URLRequest] = []
    private let arrived = AsyncStream<Void>.makeStream()
    private let released = AsyncStream<Void>.makeStream()

    init(_ answers: [Answer], holdsAnswers: Bool = false) {
        self.answers = answers
        if !holdsAnswers { release() }
    }

    var requests: [URLRequest] { lock.withLock { received } }

    func waitForRequest() async { for await _ in arrived.stream { return } }

    func release() { released.continuation.finish() }

    func respond(to request: URLRequest) async throws -> (Data, URLResponse) {
        let answer = lock.withLock {
            received.append(request)
            return answers.isEmpty ? Answer.failure : answers.removeFirst()
        }
        arrived.continuation.yield()
        for await _ in released.stream {}
        func response(_ status: Int, _ headers: [String: String] = [:]) -> URLResponse {
            HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!
        }
        switch answer {
        case .answer(let data, let etag): return (data, response(200, etag.map { ["ETag": $0] } ?? [:]))
        case .notModified: return (Data(), response(304))
        case .status(let status): return (Data(), response(status))
        case .failure: throw URLError(.notConnectedToInternet)
        }
    }
}

private extension UIView {
    var isHiddenInList: Bool { isHidden || superview?.isHiddenInList == true }

    var descendants: [UIView] { subviews.flatMap { [$0] + $0.descendants } }
}
