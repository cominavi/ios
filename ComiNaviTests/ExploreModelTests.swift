import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import XCTest
@testable import ComiNavi

@MainActor
final class ExploreModelTests: XCTestCase {
    func testSpaceLabelAddsHallDirectionAndKeepsCombinedABMarker() {
        var circle = makeExploreCircle(
            id: 1,
            day: 1,
            genreID: 10,
            name: "Circle",
            penName: "Artist",
            description: "Description",
            tags: []
        )
        circle.memberCircles = [
            circle.circle,
            makeExploreCircle(
                id: 2,
                day: 1,
                genreID: 10,
                name: "Circle",
                penName: "Artist",
                description: "Description",
                tags: []
            ).circle,
        ]

        XCTAssertEqual(circle.spaceCode, "A01a+b")
        XCTAssertEqual(circle.spaceLabel, "A01a+b")
        circle.hallName = "東1"
        XCTAssertEqual(circle.spaceCode, "A01a+b")
        XCTAssertNotEqual(circle.spaceLabel, "A01a+b")
        XCTAssertTrue(circle.spaceLabel.hasSuffix("A01a+b"))
    }

    func testDaySelectionFiltersTheEntireExploreCollection() async {
        let model = ExploreModel(circles: fixtures, selectedDay: 1)
        await model.load()

        XCTAssertEqual(model.visibleCircles.map(\.id), [1, 2, 3])

        model.select(day: 2)

        XCTAssertEqual(model.visibleCircles.map(\.id), [4])
        XCTAssertEqual(model.genreFacets, [
            ExploreGenreFacet(id: 10, name: "Animation", count: 1),
        ])
    }

    func testDaySelectionReusesActiveSearchScores() async {
        let model = ExploreModel(circles: fixtures, selectedDay: 1)
        await model.load()

        model.searchQuery = "Action"
        await model.waitForSearch()
        XCTAssertEqual(model.visibleCircles.map(\.id), [1])

        model.select(day: 2)

        XCTAssertEqual(model.visibleCircles.map(\.id), [4])
    }

    func testClearFiltersResetsEveryFilterButKeepsSearchAndSort() async {
        let model = ExploreModel(circles: fixtures, selectedDay: 1)
        await model.load()
        await model.waitForDiscoveryIndex()

        model.searchQuery = "Artist"
        await model.waitForSearch()
        model.sort = .latestShinagaki
        model.discoveryMatchMode = .all
        model.selectedGenreID = 10
        model.selectedTag = "Cute"
        model.selectedDiscoveryTermIDs = ["tag:cute"]
        model.shinagakiFilter = .available
        model.favoriteFilter = .saved
        model.selectedFavoriteColors = [.blue]
        model.attendanceFilter = .attending
        model.spaceFilter = .combinedAB

        model.clearFilters()

        XCTAssertNil(model.selectedGenreID)
        XCTAssertNil(model.selectedTag)
        XCTAssertTrue(model.selectedDiscoveryTermIDs.isEmpty)
        XCTAssertEqual(model.shinagakiFilter, .all)
        XCTAssertEqual(model.favoriteFilter, .all)
        XCTAssertTrue(model.selectedFavoriteColors.isEmpty)
        XCTAssertEqual(model.attendanceFilter, .all)
        XCTAssertEqual(model.spaceFilter, .all)
        XCTAssertEqual(model.searchQuery, "Artist")
        XCTAssertEqual(model.sort, .latestShinagaki)
        XCTAssertEqual(model.discoveryMatchMode, .all)
        XCTAssertEqual(model.visibleCircles.map(\.id), [1, 2])
    }

    func testGenreAndTagFiltersIntersect() async {
        let model = ExploreModel(circles: fixtures, selectedDay: 1)
        await model.load()

        model.selectedGenreID = 10
        model.selectedTag = "Cute"

        XCTAssertEqual(model.visibleCircles.map(\.id), [2])
    }

    func testFavoriteMutationRefreshesLoadedExploreModel() async throws {
        let store = InMemoryUserPlanStore()
        let model = ExploreModel(
            circles: [fixtures[0]],
            selectedDay: 1,
            userPlanStore: store,
            eventNumber: 108
        )
        await model.load()
        XCTAssertNil(model.bookmark(for: fixtures[0]))

        try await store.upsert(makeBookmark(color: .blue))

        try await waitUntil {
            model.bookmark(for: self.fixtures[0])?.color == .blue
        }
    }

    func testMemoOnlyBookmarkIsNotPresentedAsFavorite() async throws {
        let store = InMemoryUserPlanStore()
        try await store.upsert(makeBookmark(color: .memoOnly))
        let model = ExploreModel(
            circles: [fixtures[0]],
            selectedDay: 1,
            userPlanStore: store,
            eventNumber: 108
        )

        await model.load()

        XCTAssertNil(model.bookmark(for: fixtures[0]))
        model.favoriteFilter = .saved
        XCTAssertTrue(model.visibleCircles.isEmpty)
    }

    func testRemovingFavoriteClearsSavedOnlyResults() async throws {
        let store = InMemoryUserPlanStore()
        try await store.upsert(makeBookmark(color: .blue))
        let model = ExploreModel(
            circles: [fixtures[0]],
            selectedDay: 1,
            userPlanStore: store,
            eventNumber: 108
        )
        await model.load()
        model.favoriteFilter = .saved
        XCTAssertEqual(model.visibleCircles.map(\.id), [fixtures[0].id])

        try await store.remove(
            eventNumber: 108,
            publicCircleID: 1_001
        )

        try await waitUntil {
            model.visibleCircles.isEmpty
        }
    }

    func testSwitchingDaysClearsEveryFilterThatIsNoLongerAvailable() async {
        let model = ExploreModel(circles: fixtures, selectedDay: 1)
        await model.load()
        model.selectedGenreID = 20
        model.selectedTag = "Robots"

        model.select(day: 2)

        XCTAssertNil(model.selectedGenreID)
        XCTAssertNil(model.selectedTag)
        XCTAssertEqual(model.visibleCircles.map(\.id), [4])
        XCTAssertEqual(model.selectedDayCircleCount, 1)
    }

    func testSearchMatchesCreatorDescriptionAndTags() async {
        let model = ExploreModel(circles: fixtures, selectedDay: 1)
        await model.load()

        model.searchQuery = "Artist Two"
        await model.waitForSearch()
        XCTAssertEqual(model.visibleCircles.map(\.id), [2])

        model.searchQuery = "Robots"
        await model.waitForSearch()
        XCTAssertEqual(model.visibleCircles.map(\.id), [3])

        model.searchQuery = "Action"
        await model.waitForSearch()
        XCTAssertEqual(model.visibleCircles.map(\.id), [1])
    }

    func testActiveSearchKeepsCatalogOrderForEqualScores() async {
        let model = ExploreModel(circles: Array(fixtures.reversed()), selectedDay: 1)
        await model.load()

        model.searchQuery = "Artist"
        await model.waitForSearch()

        XCTAssertEqual(model.visibleCircles.map(\.id), [1, 2])
    }

    func testSearchIncludesOCRTextAtLowerWeightThanCatalogMetadata() async {
        let ocrOnlyCircle = makeExploreCircle(
            id: 1,
            day: 1,
            genreID: 10,
            name: "First Circle",
            penName: "First Artist",
            description: "Original goods",
            tags: [],
            enrichment: makeEnrichment(
                postID: "ocr-only",
                handle: "first_artist",
                text: "C108 お品書き",
                ocrSearchText: "限定セットあります",
                date: Date(timeIntervalSince1970: 100),
                postConfidence: .high,
                placementConfidence: .high
            )
        )
        let catalogMatchCircle = makeExploreCircle(
            id: 2,
            day: 1,
            genreID: 10,
            name: "限定セット本舗",
            penName: "Second Artist",
            description: "Original books",
            tags: []
        )
        let model = ExploreModel(
            circles: [ocrOnlyCircle, catalogMatchCircle],
            selectedDay: 1
        )
        await model.load()

        model.searchQuery = "限定セット"
        await model.waitForSearch()

        XCTAssertEqual(model.visibleCircles.map(\.id), [2, 1])
    }

    func testSearchPrefilterMatchesPrimaryAndOCRAndRespectsGraphemeBoundaries() async {
        let emojiWithModifier = makeExploreCircle(
            id: 1,
            day: 1,
            genreID: 10,
            name: "Emoji Circle 👍🏽",
            penName: "Modifier Artist",
            description: "Original goods",
            tags: []
        )
        let exactBaseEmoji = makeExploreCircle(
            id: 2,
            day: 1,
            genreID: 10,
            name: "Base Circle",
            penName: "Base Artist",
            description: "Plain emoji 👍 here",
            tags: [],
            enrichment: makeEnrichment(
                postID: "ocr-prefilter",
                handle: "base_artist",
                text: "新刊",
                ocrSearchText: "ﾎﾟｽﾀｰ限定",
                date: Date(timeIntervalSince1970: 200),
                postConfidence: .high,
                placementConfidence: .high
            )
        )
        let model = ExploreModel(
            circles: [emojiWithModifier, exactBaseEmoji],
            selectedDay: 1
        )
        await model.load()

        model.searchQuery = "👍"
        await model.waitForSearch()
        XCTAssertEqual(model.visibleCircles.map(\.id), [2])

        model.searchQuery = "ぽすたー"
        await model.waitForSearch()
        XCTAssertEqual(model.visibleCircles.map(\.id), [2])
    }

    func testSearchMatchesSpaceCodesCaseSensitivelyAndHandlesAtHandles() async {
        let lowerBlock = makeExploreCircle(
            id: 1,
            day: 1,
            genreID: 10,
            name: "Lower A Circle",
            penName: "Lower Artist",
            description: "Books",
            tags: [],
            blockName: "a",
            spaceNumber: 1,
            hallName: "東1"
        )
        let upperBlock = makeExploreCircle(
            id: 2,
            day: 1,
            genreID: 10,
            name: "Upper A Circle",
            penName: "Upper Artist",
            description: "Goods",
            tags: [],
            enrichment: makeEnrichment(
                postID: "handle-post",
                handle: "first_artist",
                text: "New release",
                date: Date(timeIntervalSince1970: 100),
                postConfidence: .high,
                placementConfidence: .high
            ),
            blockName: "A",
            spaceNumber: 2,
            hallName: "東1",
            xHandles: [
                CircleExternalLinkNormalizer.searchableXHandle(from: "https://x.com/catalog_handle"),
            ].compactMap { $0 }
        )
        let upperSpaceOneBase = makeExploreCircle(
            id: 3,
            day: 1,
            genreID: 10,
            name: "Combined Circle",
            penName: "Pair Artist",
            description: "Both sides",
            tags: [],
            blockName: "A",
            spaceNumber: 1,
            hallName: "東1"
        )
        var upperSpaceOne = upperSpaceOneBase
        upperSpaceOne.memberCircles = [
            upperSpaceOneBase.circle,
            makeExploreCircle(
                id: 4,
                day: 1,
                genreID: 10,
                name: "Combined Circle",
                penName: "Pair Artist",
                description: "Both sides",
                tags: [],
                blockName: "A",
                spaceNumber: 1,
                spaceNoSub: 1,
                hallName: "東1"
            ).circle,
        ]
        let model = ExploreModel(
            circles: [lowerBlock, upperBlock, upperSpaceOne],
            selectedDay: 1
        )
        await model.load()

        model.searchQuery = "A02a"
        await model.waitForSearch()
        XCTAssertEqual(model.visibleCircles.map(\.id), [2])

        model.searchQuery = "東1 A-02a"
        await model.waitForSearch()
        XCTAssertEqual(model.visibleCircles.map(\.id), [2])

        // Day 1 has both "a" and "A" at space 1, so lowercase prefers "a".
        model.searchQuery = "a01a"
        await model.waitForSearch()
        XCTAssertEqual(model.visibleCircles.map(\.id), [1])

        // Combined a+b circle matches both sides of its table.
        model.searchQuery = "A01b"
        await model.waitForSearch()
        XCTAssertEqual(model.visibleCircles.map(\.id), [3])

        // Only uppercase "A" exists at space 2, so lowercase falls back to "A".
        model.searchQuery = "a02a"
        await model.waitForSearch()
        XCTAssertEqual(model.visibleCircles.map(\.id), [2])

        model.searchQuery = "@first_artist"
        await model.waitForSearch()
        XCTAssertEqual(model.visibleCircles.map(\.id), [2])

        model.searchQuery = "＠catalog_handle"
        await model.waitForSearch()
        XCTAssertEqual(model.visibleCircles.map(\.id), [2])
    }

    func testSinglePassFacetsCountShinagakiHighConfidenceGenresAndTags() async {
        let high = makeExploreCircle(
            id: 1,
            day: 1,
            genreID: 10,
            name: "High Confidence",
            penName: "One",
            description: "",
            tags: ["Original", "Artbook"],
            enrichment: makeEnrichment(
                postID: "p1",
                handle: "one",
                text: "Menu",
                date: Date(timeIntervalSince1970: 100),
                postConfidence: .high,
                placementConfidence: .high
            )
        )
        let low = makeExploreCircle(
            id: 2,
            day: 1,
            genreID: 10,
            name: "Low Confidence",
            penName: "Two",
            description: "",
            tags: ["Original"],
            enrichment: makeEnrichment(
                postID: "p2",
                handle: "two",
                text: "Maybe",
                date: Date(timeIntervalSince1970: 200),
                postConfidence: .low,
                placementConfidence: .low
            )
        )
        let plain = makeExploreCircle(
            id: 3,
            day: 1,
            genreID: 20,
            name: "Catalog Only",
            penName: "Three",
            description: "",
            tags: []
        )
        let otherDay = makeExploreCircle(
            id: 4,
            day: 2,
            genreID: 20,
            name: "Day 2",
            penName: "Four",
            description: "",
            tags: ["Day2Tag"]
        )
        let model = ExploreModel(circles: [high, low, plain, otherDay], selectedDay: 1)
        await model.load()

        XCTAssertEqual(model.selectedDayCircleCount, 3)
        XCTAssertEqual(model.shinagakiCircleCount, 2)
        XCTAssertEqual(model.highConfidenceShinagakiCircleCount, 1)
        XCTAssertEqual(model.genreFacets, [
            ExploreGenreFacet(id: 10, name: "Animation", count: 2),
            ExploreGenreFacet(id: 20, name: "Technology", count: 1),
        ])
        XCTAssertEqual(model.tagFacets, [
            ExploreTagFacet(name: "Original", count: 2),
            ExploreTagFacet(name: "Artbook", count: 1),
        ])

        model.select(day: 2)
        XCTAssertEqual(model.selectedDayCircleCount, 1)
        XCTAssertEqual(model.shinagakiCircleCount, 0)
        XCTAssertEqual(model.highConfidenceShinagakiCircleCount, 0)
        XCTAssertEqual(model.genreFacets, [
            ExploreGenreFacet(id: 20, name: "Technology", count: 1),
        ])
        XCTAssertEqual(model.tagFacets, [
            ExploreTagFacet(name: "Day2Tag", count: 1),
        ])
    }

    func testSearchTreatsHiraganaAndKatakanaAsEquivalent() async {
        let circle = makeExploreCircle(
            id: 31,
            day: 1,
            genreID: 10,
            name: "アイスココナステッカー",
            penName: "カタカナ作家",
            description: "オリジナル作品",
            tags: ["ブルーアーカイブ"]
        )
        let model = ExploreModel(circles: [circle], selectedDay: 1)
        await model.load()

        model.searchQuery = "あいすここなすてっかー"
        await model.waitForSearch()
        XCTAssertEqual(model.visibleCircles.map(\.id), [31])

        model.searchQuery = "かたかな作家"
        await model.waitForSearch()
        XCTAssertEqual(model.visibleCircles.map(\.id), [31])

        model.searchQuery = "ぶるーあーかいぶ"
        await model.waitForSearch()
        XCTAssertEqual(model.visibleCircles.map(\.id), [31])
    }

    func testFacetsCountOnlyTheSelectedDay() async {
        let model = ExploreModel(circles: fixtures, selectedDay: 1)
        await model.load()

        XCTAssertEqual(model.genreFacets, [
            ExploreGenreFacet(id: 10, name: "Animation", count: 2),
            ExploreGenreFacet(id: 20, name: "Technology", count: 1),
        ])
        XCTAssertEqual(
            Dictionary(uniqueKeysWithValues: model.tagFacets.map { ($0.name, $0.count) }),
            ["Action": 1, "Cute": 1, "Robots": 1]
        )
    }

    func testDirectCuratedTagsPopulateFacetsSearchAndTagFiltering() async {
        let curatedTag = CatalogEnrichmentTag(
            termID: "work.blue-archive",
            canonicalLabel: "ブルーアーカイブ",
            kind: "work",
            provenance: [],
            matchedAlias: nil,
            evidenceLine: nil,
            mediaPath: nil,
            score: 1_000
        )
        let taggedCircle = makeExploreCircle(
            id: 21,
            day: 1,
            genreID: 10,
            name: "OCR Tagged Circle",
            penName: "Artist",
            description: "New books",
            tags: [],
            enrichment: makeEnrichment(
                postID: "ocr-tagged",
                handle: "ocr_tagged",
                text: "C108 お品書き",
                date: Date(timeIntervalSince1970: 400),
                postConfidence: .high,
                placementConfidence: .high,
                directTags: [curatedTag]
            )
        )
        let otherCircle = makeExploreCircle(
            id: 22,
            day: 1,
            genreID: 10,
            name: "Other Circle",
            penName: "Artist",
            description: "Original work",
            tags: []
        )
        let model = ExploreModel(circles: [taggedCircle, otherCircle], selectedDay: 1)

        await model.load()

        XCTAssertEqual(
            model.tagFacets,
            [ExploreTagFacet(name: "ブルーアーカイブ", count: 1)]
        )
        model.selectedTag = "ブルーアーカイブ"
        XCTAssertEqual(model.visibleCircles.map(\.id), [21])

        model.selectedTag = nil
        model.searchQuery = "ブルーアーカイブ"
        await model.waitForSearch()
        XCTAssertEqual(model.visibleCircles.map(\.id), [21])
    }

    func testTagOnlyOverlayDoesNotMasqueradeAsShinagaki() async {
        let tag = CatalogEnrichmentTag(
            termID: "content.r18",
            canonicalLabel: "R-18",
            kind: "content",
            provenance: [],
            matchedAlias: nil,
            evidenceLine: nil,
            mediaPath: nil,
            score: 1_000
        )
        let circle = makeExploreCircle(
            id: 23,
            day: 1,
            genreID: 10,
            name: "Tagged Circle",
            penName: "Artist",
            description: "New work",
            tags: [],
            enrichment: CatalogCircleEnrichment(posts: [], tags: [tag])
        )
        let model = ExploreModel(circles: [circle], selectedDay: 1)

        await model.load()

        XCTAssertEqual(model.tagFacets, [ExploreTagFacet(name: "R-18", count: 1)])
        XCTAssertEqual(model.shinagakiCircleCount, 0)
        model.shinagakiFilter = .available
        XCTAssertTrue(model.visibleCircles.isEmpty)
    }

    func testCanonicalTagLabelsDeduplicateOnlyTheCuratedSource() {
        XCTAssertEqual(
            ExploreModel.canonicalTagLabels([
                "Cute", " Ｂｌｕｅ　Ａｒｃｈｉｖｅ ", "blue archive",
                "ブルーアーカイブ", "", "Cute",
            ]),
            ["Cute", "Ｂｌｕｅ　Ａｒｃｈｉｖｅ", "ブルーアーカイブ"]
        )
    }

    func testLegacyPostAttachedTagDoesNotReachFacetsSearchOrFilters() async {
        let noisyLegacyTag = CatalogEnrichmentTag(
            termID: "legacy:provider:generic",
            canonicalLabel: "同人誌",
            kind: "format",
            provenance: [],
            matchedAlias: "doujinshi",
            evidenceLine: "generic provider label",
            mediaPath: "legacy.jpg",
            score: 300
        )
        let circle = makeExploreCircle(
            id: 41,
            day: 1,
            genreID: 10,
            name: "Travel Circle",
            penName: "Traveller",
            description: "UK travel photography",
            tags: [],
            enrichment: makeEnrichment(
                postID: "legacy-noise",
                handle: "travel_circle",
                text: "C108 お品書き",
                date: Date(timeIntervalSince1970: 400),
                postConfidence: .high,
                placementConfidence: .high,
                tags: [noisyLegacyTag]
            )
        )
        let model = ExploreModel(circles: [circle], selectedDay: 1)

        await model.load()

        XCTAssertTrue(model.tagFacets.isEmpty)
        XCTAssertTrue(model.allCircles[0].tags.isEmpty)
        model.searchQuery = "同人誌"
        await model.waitForSearch()
        XCTAssertTrue(model.visibleCircles.isEmpty)
        model.searchQuery = ""
        model.selectedTag = "同人誌"
        XCTAssertTrue(model.visibleCircles.isEmpty)
    }

    func testDirectCuratedTagsSurviveEnrichmentMerge() {
        let work = CatalogEnrichmentTag(
            termID: "work.vocaloid",
            canonicalLabel: "VOCALOID",
            kind: "work",
            provenance: [],
            matchedAlias: nil,
            evidenceLine: nil,
            mediaPath: nil,
            score: 1_000
        )
        let character = CatalogEnrichmentTag(
            termID: "character.hatsune-miku",
            canonicalLabel: "初音ミク",
            kind: "character",
            provenance: [],
            matchedAlias: nil,
            evidenceLine: nil,
            mediaPath: nil,
            score: 1_000
        )
        let first = CatalogCircleEnrichment(posts: [], tags: [work])
        let second = CatalogCircleEnrichment(posts: [], tags: [character])

        let merged = first.merging(second)

        XCTAssertEqual(merged.tagLabels, ["VOCALOID", "初音ミク"])
    }

    func testShinagakiFiltersDistinguishAvailableAndHighConfidenceMatches() async {
        let model = ExploreModel(circles: enrichedFixtures, selectedDay: 1)
        await model.load()

        XCTAssertEqual(model.shinagakiCircleCount, 2)
        XCTAssertEqual(model.highConfidenceShinagakiCircleCount, 1)

        model.shinagakiFilter = .available
        XCTAssertEqual(model.visibleCircles.map(\.id), [1, 2])

        model.shinagakiFilter = .highConfidence
        XCTAssertEqual(model.visibleCircles.map(\.id), [2])
    }

    func testSpaceFilterDistinguishesCombinedABFromSingleSpaceCircles() async {
        var combined = fixtures[0]
        let secondHalf = makeExploreCircle(
            id: 5,
            day: 1,
            genreID: 10,
            name: combined.displayName,
            penName: "Artist One",
            description: "Illustration books",
            tags: ["Action"]
        )
        combined.memberCircles = [combined.circle, secondHalf.circle]
        let model = ExploreModel(circles: [combined, fixtures[1]], selectedDay: 1)
        await model.load()

        model.spaceFilter = .combinedAB
        XCTAssertEqual(model.visibleCircles.map(\.id), [1])

        model.spaceFilter = .singleSpace
        XCTAssertEqual(model.visibleCircles.map(\.id), [2])
    }

    func testCombinedABBookmarkUsesNewestMemberForColorFiltering() async throws {
        var combined = fixtures[0]
        let secondHalf = makeExploreCircle(
            id: 5,
            day: 1,
            genreID: 10,
            name: combined.displayName,
            penName: "Artist One",
            description: "Illustration books",
            tags: ["Action"]
        )
        combined.memberCircles = [combined.circle, secondHalf.circle]
        let store = InMemoryUserPlanStore()
        try await store.upsert([
            makeBookmark(
                color: .blue,
                publicCircleID: 1_001,
                catalogCircleID: combined.circle.id,
                modifiedAt: Date(timeIntervalSince1970: 1_000)
            ),
            makeBookmark(
                color: .red,
                publicCircleID: 1_005,
                catalogCircleID: secondHalf.circle.id,
                modifiedAt: Date(timeIntervalSince1970: 2_000)
            ),
        ])
        let model = ExploreModel(
            circles: [combined],
            selectedDay: 1,
            userPlanStore: store,
            eventNumber: 108
        )
        await model.load()

        XCTAssertEqual(model.bookmark(for: combined)?.color, .red)
        model.selectedFavoriteColors = [.blue]
        XCTAssertTrue(model.visibleCircles.isEmpty)
        model.selectedFavoriteColors = [.red]
        XCTAssertEqual(model.visibleCircles.map(\.id), [combined.id])
    }

    func testAttendanceFilterUsesConfirmedAndWithdrawalClaims() async {
        let attending = makeExploreCircle(
            id: 11,
            day: 1,
            genreID: 10,
            name: "Attending",
            penName: "Artist",
            description: "Attending",
            tags: [],
            enrichment: makeEnrichment(
                postID: "attending",
                handle: "attending",
                text: "参加します",
                date: Date(timeIntervalSince1970: 100),
                postConfidence: .high,
                placementConfidence: .high,
                attendanceClaims: [makeAttendanceClaim(id: "attending", status: .attending)]
            )
        )
        let withdrawn = makeExploreCircle(
            id: 12,
            day: 1,
            genreID: 10,
            name: "Withdrawn",
            penName: "Artist",
            description: "Withdrawn",
            tags: [],
            enrichment: makeEnrichment(
                postID: "withdrawn",
                handle: "withdrawn",
                text: "欠席します",
                date: Date(timeIntervalSince1970: 200),
                postConfidence: .high,
                placementConfidence: .high,
                attendanceClaims: [makeAttendanceClaim(id: "withdrawn", status: .withdrawn)]
            )
        )
        let model = ExploreModel(circles: [attending, withdrawn], selectedDay: 1)
        await model.load()

        model.attendanceFilter = .attending
        XCTAssertEqual(model.visibleCircles.map(\.id), [11])

        model.attendanceFilter = .withdrawn
        XCTAssertEqual(model.visibleCircles.map(\.id), [12])
    }

    func testLatestShinagakiSortKeepsCatalogOrderAsStableFallback() async {
        let model = ExploreModel(circles: enrichedFixtures, selectedDay: 1)
        await model.load()

        model.sort = .latestShinagaki

        XCTAssertEqual(model.visibleCircles.map(\.id), [2, 1, 3])
    }

    func testCoverPrefersTheFirstNonVideoShinagakiImage() {
        let videoURL = URL(string: "https://example.com/video.mp4")!
        let imageURL = URL(string: "https://example.com/shinagaki.jpg")!
        let previewURL = URL(string: "https://example.com/shinagaki-preview.jpg")!
        let circle = makeExploreCircle(
            id: 9,
            day: 1,
            genreID: 10,
            name: "Covered Circle",
            penName: "Artist",
            description: "Has a shinagaki",
            tags: [],
            enrichment: makeEnrichment(
                postID: "cover",
                handle: "cover_handle",
                text: "お品書き",
                date: Date(timeIntervalSince1970: 300),
                postConfidence: .high,
                placementConfidence: .high,
                media: [
                    CatalogShinagakiMedia(
                        kind: .video,
                        url: videoURL,
                        previewURL: nil
                    ),
                    CatalogShinagakiMedia(
                        kind: .photo,
                        url: imageURL,
                        previewURL: previewURL
                    ),
                ]
            )
        )

        XCTAssertEqual(circle.preferredCoverURL, previewURL)
        XCTAssertEqual(circle.preferredCoverURLs, [previewURL, imageURL])
    }

    func testCoverScansLaterPostsWhenThePrimaryPostOnlyHasVideo() {
        let videoURL = URL(string: "https://example.com/video.mp4")!
        let imageURL = URL(string: "https://example.com/later-shinagaki.jpg")!
        let previewURL = URL(string: "https://example.com/later-shinagaki-preview.jpg")!
        let videoPost = makeEnrichment(
            postID: "video-only",
            handle: "video_handle",
            text: "Video",
            date: Date(timeIntervalSince1970: 400),
            postConfidence: .high,
            placementConfidence: .high,
            media: [
                CatalogShinagakiMedia(
                    kind: .video,
                    url: videoURL,
                    previewURL: nil
                ),
            ]
        ).posts[0]
        let imagePost = makeEnrichment(
            postID: "later-image",
            handle: "image_handle",
            text: "お品書き",
            date: Date(timeIntervalSince1970: 300),
            postConfidence: .high,
            placementConfidence: .high,
            media: [
                CatalogShinagakiMedia(
                    kind: .photo,
                    url: imageURL,
                    previewURL: previewURL
                ),
            ]
        ).posts[0]
        let circle = makeExploreCircle(
            id: 10,
            day: 1,
            genreID: 10,
            name: "Later Cover Circle",
            penName: "Artist",
            description: "Has a later shinagaki image",
            tags: [],
            enrichment: CatalogCircleEnrichment(posts: [videoPost, imagePost])
        )

        XCTAssertEqual(circle.preferredCoverURL, previewURL)
    }

    func testCoverUsesOriginalImageWhenThereIsNoPreview() {
        let imageURL = URL(string: "https://example.com/full-size-shinagaki.jpg")!
        let circle = makeExploreCircle(
            id: 11,
            day: 1,
            genreID: 10,
            name: "Full-size Cover Circle",
            penName: "Artist",
            description: "Has an original shinagaki image",
            tags: [],
            enrichment: makeEnrichment(
                postID: "original-image",
                handle: "original_handle",
                text: "お品書き",
                date: Date(timeIntervalSince1970: 300),
                postConfidence: .high,
                placementConfidence: .high,
                media: [
                    CatalogShinagakiMedia(
                        kind: .photo,
                        url: imageURL,
                        previewURL: nil
                    ),
                ]
            )
        )

        XCTAssertEqual(circle.preferredCoverURL, imageURL)
    }

    func testCoverIsAbsentWhenShinagakiOnlyContainsVideo() {
        let videoURL = URL(string: "https://example.com/shinagaki.mp4")!
        let circle = makeExploreCircle(
            id: 12,
            day: 1,
            genreID: 10,
            name: "Video-only Circle",
            penName: "Artist",
            description: "Has no still shinagaki image",
            tags: [],
            enrichment: makeEnrichment(
                postID: "video-only-cover",
                handle: "video_only_handle",
                text: "Video",
                date: Date(timeIntervalSince1970: 300),
                postConfidence: .high,
                placementConfidence: .high,
                media: [
                    CatalogShinagakiMedia(
                        kind: .video,
                        url: videoURL,
                        previewURL: nil
                    ),
                ]
            )
        )

        XCTAssertNil(circle.preferredCoverURL)
        XCTAssertTrue(circle.preferredCoverURLs.isEmpty)
    }

    func testLightboxPagesSpanPostsWithoutDuplicatingURLFallbacks() throws {
        let originalURL = try XCTUnwrap(
            URL(string: "https://example.com/shared-original.jpg")
        )
        let previewURL = try XCTUnwrap(
            URL(string: "https://example.com/shared-preview.jpg")
        )
        let firstPost = makeEnrichment(
            postID: "first-post",
            handle: "first_handle",
            text: "First",
            date: Date(timeIntervalSince1970: 400),
            postConfidence: .high,
            placementConfidence: .high,
            media: [
                CatalogShinagakiMedia(
                    kind: .photo,
                    url: originalURL,
                    previewURL: previewURL
                ),
            ]
        ).posts[0]
        let secondPost = makeEnrichment(
            postID: "second-post",
            handle: "second_handle",
            text: "Second",
            date: Date(timeIntervalSince1970: 300),
            postConfidence: .high,
            placementConfidence: .high,
            media: [
                CatalogShinagakiMedia(
                    kind: .photo,
                    url: originalURL,
                    previewURL: previewURL
                ),
            ]
        ).posts[0]
        let circle = makeExploreCircle(
            id: 13,
            day: 1,
            genreID: 10,
            name: "Multi-post Circle",
            penName: "Artist",
            description: "Two posts",
            tags: [],
            enrichment: CatalogCircleEnrichment(posts: [firstPost, secondPost])
        )

        let presentation = try XCTUnwrap(circle.shinagakiLightboxPresentation)

        XCTAssertEqual(
            presentation.pages.map(\.id),
            ["first-post-media-0", "second-post-media-0"]
        )
        XCTAssertEqual(presentation.pages.count, 2)
        XCTAssertEqual(
            presentation.pages.compactMap(\.originalURL),
            [originalURL, originalURL]
        )
        XCTAssertEqual(
            presentation.pages.compactMap(\.previewURL),
            [previewURL, previewURL]
        )
        XCTAssertEqual(presentation.selectedPageID, "first-post-media-0")
    }

    func testLightboxSkipsUnpreviewableVideoAndSelectsTheCardCover() throws {
        let videoURL = try XCTUnwrap(URL(string: "https://example.com/video.mp4"))
        let videoPreviewURL = try XCTUnwrap(
            URL(string: "https://example.com/video-preview.jpg")
        )
        let imageURL = try XCTUnwrap(URL(string: "https://example.com/menu.jpg"))
        let imagePreviewURL = try XCTUnwrap(
            URL(string: "https://example.com/menu-preview.jpg")
        )
        let circle = makeExploreCircle(
            id: 14,
            day: 1,
            genreID: 10,
            name: "Mixed-media Circle",
            penName: "Artist",
            description: "Videos and a menu",
            tags: [],
            enrichment: makeEnrichment(
                postID: "mixed-post",
                handle: "mixed_handle",
                text: "Mixed",
                date: Date(timeIntervalSince1970: 300),
                postConfidence: .high,
                placementConfidence: .high,
                media: [
                    CatalogShinagakiMedia(
                        kind: .video,
                        url: videoURL,
                        previewURL: nil
                    ),
                    CatalogShinagakiMedia(
                        kind: .video,
                        url: videoURL,
                        previewURL: videoPreviewURL
                    ),
                    CatalogShinagakiMedia(
                        kind: .photo,
                        url: imageURL,
                        previewURL: imagePreviewURL
                    ),
                ]
            )
        )

        let presentation = try XCTUnwrap(circle.shinagakiLightboxPresentation)

        XCTAssertEqual(
            presentation.pages.map(\.id),
            ["mixed-post-media-1", "mixed-post-media-2"]
        )
        XCTAssertEqual(presentation.pages[0].originalURL, videoPreviewURL)
        XCTAssertNil(presentation.pages[0].previewURL)
        XCTAssertEqual(presentation.selectedPageID, "mixed-post-media-2")
    }

    @MainActor
    func testLightboxControllerIgnoresCancelledFallbackLoad() async {
        let firstCircle = makeExploreCircle(
            id: 15,
            day: 1,
            genreID: 10,
            name: "First Circle",
            penName: "Artist",
            description: "",
            tags: []
        )
        let secondCircle = makeExploreCircle(
            id: 16,
            day: 1,
            genreID: 10,
            name: "Second Circle",
            penName: "Artist",
            description: "",
            tags: []
        )
        let firstImage = UIGraphicsImageRenderer(
            size: CGSize(width: 20, height: 20)
        ).image { _ in }
        let secondImage = UIGraphicsImageRenderer(
            size: CGSize(width: 40, height: 20)
        ).image { _ in }
        let controller = ExploreArtworkLightboxController()

        controller.present(circle: firstCircle) {
            try? await Task.sleep(for: .milliseconds(100))
            return firstImage
        }
        await Task.yield()
        controller.present(circle: secondCircle) {
            secondImage
        }
        for _ in 0..<10 where controller.presentation == nil {
            await Task.yield()
        }

        XCTAssertEqual(
            controller.presentation?.selectedPageID,
            "circle-16-cover"
        )
        try? await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(
            controller.presentation?.selectedPageID,
            "circle-16-cover"
        )
    }

    func testCoverRetriesOriginalShinagakiBeforeCircleFallback() async {
        let previewURL = URL(string: "https://example.com/preview.jpg")!
        let originalURL = URL(string: "https://example.com/original.jpg")!
        let originalImage = Data([1, 2, 3])
        var attemptedURLs: [URL] = []

        let resolved = await ExploreModel.resolveCoverImageData(
            shinagakiURLs: [previewURL, originalURL],
            loadShinagaki: { url in
                attemptedURLs.append(url)
                return url == originalURL
                    ? ExploreCoverCandidate(data: originalImage, targetCoverage: 1)
                    : nil
            },
            loadCircleCover: {
                XCTFail("The original Shinagaki should win before circle fallback")
                return Data([9])
            }
        )

        XCTAssertEqual(attemptedURLs, [previewURL, originalURL])
        XCTAssertEqual(resolved, originalImage)
    }

    func testCoverSkipsUndersizedPreviewForSufficientOriginal() async {
        let previewURL = URL(string: "https://example.com/preview.jpg")!
        let originalURL = URL(string: "https://example.com/original.jpg")!
        let previewImage = Data([1])
        let originalImage = Data([2])
        var attemptedURLs: [URL] = []

        let resolved = await ExploreModel.resolveCoverImageData(
            shinagakiURLs: [previewURL, originalURL],
            loadShinagaki: { url in
                attemptedURLs.append(url)
                if url == previewURL {
                    return ExploreCoverCandidate(
                        data: previewImage,
                        targetCoverage: 0.25
                    )
                }
                return ExploreCoverCandidate(
                    data: originalImage,
                    targetCoverage: 1
                )
            },
            loadCircleCover: {
                XCTFail("A sufficient Shinagaki original should win")
                return Data([9])
            }
        )

        XCTAssertEqual(attemptedURLs, [previewURL, originalURL])
        XCTAssertEqual(resolved, originalImage)
    }

    func testCoverKeepsUndersizedShinagakiWhenNoBetterShinagakiLoads() async {
        let previewURL = URL(string: "https://example.com/preview.jpg")!
        let originalURL = URL(string: "https://example.com/original.jpg")!
        let previewImage = Data([1])

        let resolved = await ExploreModel.resolveCoverImageData(
            shinagakiURLs: [previewURL, originalURL],
            loadShinagaki: { url in
                url == previewURL
                    ? ExploreCoverCandidate(data: previewImage, targetCoverage: 0.5)
                    : nil
            },
            loadCircleCover: {
                XCTFail("An available Shinagaki should remain preferred")
                return Data([9])
            }
        )

        XCTAssertEqual(resolved, previewImage)
    }

    func testCoverKeepsTheBestOfMultipleUndersizedShinagakiImages() async {
        let previewURL = URL(string: "https://example.com/preview.jpg")!
        let originalURL = URL(string: "https://example.com/original.jpg")!
        let previewImage = Data([1])
        let originalImage = Data([2])

        let resolved = await ExploreModel.resolveCoverImageData(
            shinagakiURLs: [previewURL, originalURL],
            loadShinagaki: { url in
                url == previewURL
                    ? ExploreCoverCandidate(data: previewImage, targetCoverage: 0.2)
                    : ExploreCoverCandidate(data: originalImage, targetCoverage: 0.85)
            },
            loadCircleCover: {
                XCTFail("An available Shinagaki should remain preferred")
                return Data([9])
            }
        )

        XCTAssertEqual(resolved, originalImage)
    }

    func testCoverFallsBackToCircleImageAfterAllShinagakiURLsFail() async {
        let previewURL = URL(string: "https://example.com/preview.jpg")!
        let originalURL = URL(string: "https://example.com/original.jpg")!
        let circleImage = Data([9, 8, 7])
        var attemptedURLs: [URL] = []

        let resolved = await ExploreModel.resolveCoverImageData(
            shinagakiURLs: [previewURL, originalURL],
            loadShinagaki: { url in
                attemptedURLs.append(url)
                return nil
            },
            loadCircleCover: { circleImage }
        )

        XCTAssertEqual(attemptedURLs, [previewURL, originalURL])
        XCTAssertEqual(resolved, circleImage)
    }

    func testResolvedCoverPreservesShinagakiProvenance() async {
        let shinagakiURL = URL(string: "https://example.com/shinagaki.jpg")!
        let shinagakiImage = Data([1, 2, 3])

        let resolved = await ExploreModel.resolveCoverImage(
            shinagakiURLs: [shinagakiURL],
            loadShinagaki: { _ in
                ExploreCoverCandidate(data: shinagakiImage, targetCoverage: 1)
            },
            loadCircleCover: {
                XCTFail("A loaded Shinagaki should win")
                return Data([9])
            }
        )

        XCTAssertEqual(
            resolved,
            ExploreResolvedCover(data: shinagakiImage, source: .shinagaki(shinagakiURL))
        )
    }

    func testResolvedCoverMarksCatalogFallbackAsCircleArtwork() async {
        let shinagakiURL = URL(string: "https://example.com/missing.jpg")!
        let circleImage = Data([9, 8, 7])

        let resolved = await ExploreModel.resolveCoverImage(
            shinagakiURLs: [shinagakiURL],
            loadShinagaki: { _ in nil },
            loadCircleCover: { circleImage }
        )

        XCTAssertEqual(
            resolved,
            ExploreResolvedCover(data: circleImage, source: .circle)
        )
    }

    func testCoverThumbnailDownsamplingCoversMixedSourceAspectsWithoutUpscaling() async throws {
        let targetPixelSize = ExploreLayoutMetrics
            .artworkPixelSize(width: 76, displayScale: 3)
        XCTAssertEqual(targetPixelSize, ExploreArtworkPixelSize(width: 228, height: 323))

        let sourceSizes = [
            ExploreArtworkPixelSize(width: 1_200, height: 800),
            ExploreArtworkPixelSize(width: 800, height: 800),
            ExploreArtworkPixelSize(width: 840, height: 1_188),
            ExploreArtworkPixelSize(width: 500, height: 1_200),
        ]

        for sourceSize in sourceSizes {
            let sourceData = try makeImageData(
                width: sourceSize.width,
                height: sourceSize.height
            )
            let downsampledData = await ExploreModel.downsampledThumbnailData(
                from: sourceData,
                targetPixelSize: targetPixelSize
            )
            let thumbnailData = try XCTUnwrap(downsampledData)
            let thumbnailSize = try imagePixelSize(from: thumbnailData)

            XCTAssertGreaterThanOrEqual(
                thumbnailSize.width,
                targetPixelSize.width,
                "Source \(sourceSize.cacheKey) did not cover the target width"
            )
            XCTAssertGreaterThanOrEqual(
                thumbnailSize.height,
                targetPixelSize.height,
                "Source \(sourceSize.cacheKey) did not cover the target height"
            )
            XCTAssertLessThanOrEqual(
                max(thumbnailSize.width, thumbnailSize.height),
                max(sourceSize.width, sourceSize.height)
            )
        }
    }

    func testThumbnailMaximumPixelDimensionUsesAspectFillScale() {
        let target = ExploreArtworkPixelSize(width: 228, height: 325)

        XCTAssertEqual(
            ExploreModel.thumbnailMaximumPixelDimension(
                sourcePixelSize: ExploreArtworkPixelSize(width: 1_200, height: 800),
                targetPixelSize: target
            ),
            488
        )
        XCTAssertEqual(
            ExploreModel.thumbnailMaximumPixelDimension(
                sourcePixelSize: ExploreArtworkPixelSize(width: 500, height: 1_200),
                targetPixelSize: target
            ),
            548
        )
    }

    func testGalleryCoverResolutionTracksRenderedArtworkWidth() {
        XCTAssertEqual(
            ExploreLayoutMetrics.artworkPixelSize(
                width: 390,
                displayScale: 3
            ),
            ExploreArtworkPixelSize(width: 1_170, height: 1_655)
        )
    }

    func testSearchAndDiscoveryIncludeCrawledPostTextAndXHandle() async {
        let model = ExploreModel(circles: enrichedFixtures, selectedDay: 1)
        await model.load()

        model.searchQuery = "rare_handle"
        await model.waitForSearch()
        XCTAssertEqual(model.visibleCircles.map(\.id), [2])

        model.searchQuery = "限定アクキー"
        await model.waitForSearch()
        XCTAssertEqual(model.visibleCircles.map(\.id), [2])
    }

    func testRapidSearchChangesOnlyApplyTheLatestQuery() async {
        let model = ExploreModel(circles: fixtures, selectedDay: 1)
        await model.load()

        model.searchQuery = "Artist"
        model.searchQuery = "Robots"
        await model.waitForSearch()

        XCTAssertEqual(model.visibleCircles.map(\.id), [3])
    }

    func testDiscoveryCloudContainsPopularTagsOrderedByCircleCount() {
        let documents = [
            ExploreDiscoveryDocument(
                circleID: 1,
                tags: ["Cute", "Action"]
            ),
            ExploreDiscoveryDocument(
                circleID: 2,
                tags: ["Action"]
            ),
            ExploreDiscoveryDocument(
                circleID: 3,
                tags: ["Robots"]
            ),
        ]

        let index = ExploreDiscoveryIndexBuilder.build(from: documents)

        XCTAssertEqual(index.terms.map(\.id), ["tag:action", "tag:cute", "tag:robots"])
        XCTAssertEqual(index.terms.map(\.count), [2, 1, 1])
        XCTAssertEqual(index.circleIDsByTermID["tag:action"], [1, 2])
        XCTAssertEqual(Set(index.terms.map(\.kind)), [.tag])
        XCTAssertFalse(index.terms.contains { $0.id.hasPrefix("genre:") })
        XCTAssertFalse(index.terms.contains { $0.id.hasPrefix("keyword:") })

        let limited = ExploreDiscoveryIndexBuilder.build(from: documents, tagLimit: 2)
        XCTAssertEqual(limited.terms.map(\.id), ["tag:action", "tag:cute"])
    }

    func testPopularTagsSupportAnyAndAllMatching() async {
        var overlappingFixtures = fixtures
        overlappingFixtures[0].tags = ["Action", "Cute"]
        overlappingFixtures[1].tags = ["Action"]
        let model = ExploreModel(circles: overlappingFixtures, selectedDay: 1)
        await model.load()
        await model.waitForDiscoveryIndex()

        model.toggleDiscoveryTerm("tag:action")
        model.toggleDiscoveryTerm("tag:cute")
        XCTAssertEqual(model.visibleCircles.map(\.id), [1, 2])

        model.discoveryMatchMode = .all
        XCTAssertEqual(model.visibleCircles.map(\.id), [1])
    }

    func testMissingDiscoveryTermsAreFalseForAnyAndAllMatching() async {
        let model = ExploreModel(circles: fixtures, selectedDay: 1)
        await model.load()
        await model.waitForDiscoveryIndex()

        model.toggleDiscoveryTerm("tag:action")
        model.toggleDiscoveryTerm("tag:missing")
        XCTAssertEqual(model.visibleCircles.map(\.id), [1])

        model.discoveryMatchMode = .all
        XCTAssertTrue(model.visibleCircles.isEmpty)

        model.toggleDiscoveryTerm("tag:action")
        model.discoveryMatchMode = .any
        XCTAssertTrue(model.visibleCircles.isEmpty)
    }

    func testChangingDayClearsDiscoveryInterestsAndRebuildsTheCloud() async {
        let model = ExploreModel(circles: fixtures, selectedDay: 1)
        await model.load()
        await model.waitForDiscoveryIndex()
        model.toggleDiscoveryTerm("tag:cute")

        model.select(day: 2)
        await model.waitForDiscoveryIndex()

        XCTAssertTrue(model.selectedDiscoveryTermIDs.isEmpty)
        XCTAssertEqual(model.visibleCircles.map(\.id), [4])
        XCTAssertTrue(model.discoveryTerms.contains { $0.id == "tag:action" })
        XCTAssertFalse(model.discoveryTerms.contains { $0.id == "tag:cute" })
    }

    /// The demo and App Review catalogs have no tags. Explore shows the
    /// "Popular tags" section while discovery loads, so a loading state for
    /// them flashed the section's skeleton above the grid on every load and
    /// day switch, then removed it.
    func testUntaggedCatalogNeverEntersDiscoveryLoading() async {
        let circles = [
            makeExploreCircle(
                id: 1, day: 1, genreID: 10, name: "Alpha", penName: "A",
                description: "", tags: []
            ),
            makeExploreCircle(
                id: 2, day: 2, genreID: 10, name: "Beta", penName: "B",
                description: "", tags: []
            ),
        ]
        let model = ExploreModel(circles: circles, selectedDay: 1)

        await model.load()
        XCTAssertFalse(model.isDiscoveryLoading)
        XCTAssertTrue(model.discoveryTerms.isEmpty)

        model.select(day: 2)
        XCTAssertFalse(model.isDiscoveryLoading)
        XCTAssertTrue(model.discoveryTerms.isEmpty)
        XCTAssertEqual(model.visibleCircles.map(\.id), [2])
    }

    /// Explore shows the skeleton while this is true and "No circles found"
    /// after it. Before the load task started, `isLoading` was still false,
    /// so the first frames showed the empty state.
    func testModelAwaitsCirclesUntilTheFirstLoadFinishes() async {
        let model = ExploreModel(circles: fixtures, selectedDay: 1)
        XCTAssertTrue(model.isAwaitingCircles)

        await model.load()
        XCTAssertFalse(model.isAwaitingCircles)

        let empty = ExploreModel(circles: [], selectedDay: 1)
        XCTAssertTrue(empty.isAwaitingCircles)
        await empty.load()
        XCTAssertFalse(empty.isAwaitingCircles, "An empty catalog shows its empty state")
    }

    func testTaggedDayStillBuildsItsPopularTags() async {
        let model = ExploreModel(circles: fixtures, selectedDay: 1)
        await model.load()
        await model.waitForDiscoveryIndex()

        XCTAssertFalse(model.isDiscoveryLoading)
        XCTAssertFalse(model.discoveryTerms.isEmpty)
    }

    func testJapaneseSearchNormalizerMatchesReferenceTransform() {
        let japaneseLocale = Locale(identifier: "ja_JP")
        func reference(_ value: String) -> String {
            let folded = value
                .precomposedStringWithCompatibilityMapping
                .replacingOccurrences(of: "\u{301C}", with: "~")
                .folding(
                    options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                    locale: japaneseLocale
                )
            let katakana = folded.applyingTransform(.hiraganaToKatakana, reverse: false) ?? folded
            return katakana.precomposedStringWithCanonicalMapping
        }

        let samples = [
            "",
            "abcXYZ123_@Handle",
            "hello world",
            "ぁあぃいぅうぇえぉおかがきぎくぐけげこごさざしじすずせぜそぞただちぢっつづてでとどなにぬねのはばぱひびぴふぶぷへべぺほぼぽまみむめもゃやゅゆょよらりるれろゎわゐゑをんゔゝゞ",
            "ゕゖゟヿ",
            "か\u{3099}き\u{3099}は\u{309A}ウ\u{3099}ｶﾞｷﾞﾊﾟｳﾞ",
            "ブルーアーカイブ 〜冬コミ限定〜 ～波ダッシュ～",
            "㈱ ㌀ ① ＡＢＣ１２３ ｱｲｳｴｵ",
            "Café naïve résumé ﬃ",
        ]
        for sample in samples {
            XCTAssertEqual(
                JapaneseSearchNormalizer.normalize(sample),
                reference(sample),
                "Mismatch for sample: \(sample)"
            )
        }
    }

    func testMultiCoreExploreIndexBuildAndSearchPreservesOrderAndMatches() async throws {
        // 4,100 circles exercises both concurrent index build (>= 2,048) and
        // concurrent search scoring (>= 4,096).
        var largeCatalog: [ExploreCircle] = (1...4_100).map { id in
            makeExploreCircle(
                id: id,
                day: 1,
                genreID: 10,
                name: "Circle \(id)",
                penName: "Author \(id)",
                description: "Catalog entry \(id)",
                tags: [],
                blockName: "A",
                spaceNumber: id
            )
        }
        let targetEnrichment = makeEnrichment(
            postID: "ocr-target",
            handle: "booth_owner",
            text: "メニュー",
            ocrSearchText: "限定アクスタセット",
            date: Date(timeIntervalSince1970: 1_700_000_000),
            postConfidence: .high,
            placementConfidence: .high
        )
        largeCatalog[123] = makeExploreCircle(
            id: 124,
            day: 1,
            genreID: 10,
            name: "しらすサークル",
            penName: "Shirasu",
            description: "新刊あり",
            tags: [],
            enrichment: targetEnrichment,
            blockName: "ア",
            spaceNumber: 12,
            spaceNoSub: 0,
            hallName: "東1"
        )

        let model = ExploreModel(circles: largeCatalog, selectedDay: 1)
        await model.load()
        XCTAssertEqual(model.visibleCircles.map(\.id), Array(1...4_100))

        model.searchQuery = "東地区 “ア”ブロック－12a"
        await model.waitForSearch()
        XCTAssertEqual(model.visibleCircles.map(\.id), [124])

        model.searchQuery = "限定アクスタ"
        await model.waitForSearch()
        XCTAssertEqual(model.visibleCircles.map(\.id), [124])

        model.searchQuery = "シラス"
        await model.waitForSearch()
        XCTAssertEqual(model.visibleCircles.map(\.id), [124])
    }

    // MARK: A feed generation that arrives after the first load

    func testFirstInstallFillsExploreWhenTheDownloadEnds() async throws {
        let feed = FeedStub()
        let model = await makeFeedModel(feed)
        XCTAssertEqual(model.shinagakiCircleCount, 0)
        XCTAssertEqual(model.visibleCircles.map(\.id), [1, 2, 3])

        feed.store([1: menu("a"), 3: menu("c")])
        try await waitUntil { model.shinagakiCircleCount == 2 }

        XCTAssertEqual(model.visibleCircles.map(\.id), [1, 2, 3])
        XCTAssertEqual(model.visibleCircles.map(\.hasShinagaki), [true, false, true])
        XCTAssertEqual(model.highConfidenceShinagakiCircleCount, 2)
    }

    func testNewGenerationChangesAnOpenListInPlace() async throws {
        let feed = FeedStub([1: menu("old")])
        let model = await makeFeedModel(feed, circles: [1: menu("old")])
        model.resultsDidMove(toTop: false)

        feed.store([1: menu("new"), 2: menu("b")])
        try await waitUntil { model.visibleCircles[1].hasShinagaki }

        XCTAssertFalse(model.hasPendingFeedUpdate)
        XCTAssertEqual(model.visibleCircles.map(\.id), [1, 2, 3])
        XCTAssertEqual(
            model.visibleCircles.map { $0.enrichment?.posts.map(\.id) },
            [["new"], ["b"], nil]
        )
    }

    func testNewGenerationChangesTheCoversOfTheOpenGalleryInPlace() async throws {
        let feed = FeedStub()
        let model = await makeFeedModel(feed)
        func update(_ id: Int) throws -> CatalogCircleEnrichment {
            try makeEnrichment(
                postID: "\(id)", handle: "circle", text: "Item list", date: Date(timeIntervalSince1970: 100),
                postConfidence: .high, placementConfidence: .high,
                media: [CatalogShinagakiMedia(
                    kind: .photo, url: XCTUnwrap(URL(string: "http://127.0.0.1:1/\(id).jpg")), previewURL: nil
                )]
            )
        }
        func store(_ cover: ExploreDecodedCover, circleID: Int, _ enrichment: CatalogCircleEnrichment?) throws {
            var circle = try XCTUnwrap(model.visibleCircles.first { $0.id == circleID })
            circle.enrichment = enrichment
            storeAtEverySize(cover, for: circle, in: model)
        }
        // The new cover of circle 1 is decoded. The one of circle 2 is not.
        let oldCover1 = makeCover(.red), newCover1 = try makeCover(.blue, source: .shinagaki(XCTUnwrap(URL(string: "http://127.0.0.1:1/1.jpg")))), oldCover2 = makeCover(.green)
        try store(oldCover1, circleID: 1, nil)
        try store(newCover1, circleID: 1, update(1))
        try store(oldCover2, circleID: 2, nil)
        let scene = try XCTUnwrap(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        )
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        window.rootViewController = UIHostingController(rootView: FeedGallery(model: model))
        window.isHidden = false
        defer { window.isHidden = true }
        try await waitUntil { shows(oldCover1, in: window.layer) && shows(oldCover2, in: window.layer) }

        try feed.store([1: update(1), 2: update(2)])
        try await waitUntil { shows(newCover1, in: window.layer) }

        XCTAssertFalse(shows(oldCover1, in: window.layer))
        XCTAssertTrue(shows(oldCover2, in: window.layer), "A card lost its cover before the new one was decoded")
    }

    // MARK: An item list picture that does not load

    func testTheWaitForAFailedPictureGrowsAndEndsWithASuccess() throws {
        let url = try XCTUnwrap(URL(string: "https://example.invalid/menu.jpg"))
        var now = Date(timeIntervalSince1970: 0)
        var retry = ExploreCoverRetry()
        XCTAssertTrue(retry.mayLoad(url, at: now))

        for wait in [30.0, 120, 120, 120] {
            retry.recordFailure(url, at: now)
            retry.recordFailure(url, at: now.addingTimeInterval(1))
            XCTAssertFalse(retry.mayLoad(url, at: now.addingTimeInterval(wait - 1)))
            now.addTimeInterval(wait)
            XCTAssertTrue(retry.mayLoad(url, at: now))
        }

        retry.recordFailure(url, at: now)
        retry.recordSuccess(url)
        XCTAssertTrue(retry.mayLoad(url, at: now))
    }

    func testACardAsksAgainForAPictureThatDidNotLoad() async throws {
        let pictures = CoverStub()
        pictures.booth = try XCTUnwrap(makeCover(.red).image.pngData())
        let circle = try makeCircleWithPictures()
        let model = ExploreModel(circles: [circle], selectedDay: 1, coverLoading: pictures.loading)
        await model.load()
        // The booth picture is in the place of the item list picture at every
        // size, so only a card that asks again can show the item list.
        let standIn = makeCover(.red)
        storeAtEverySize(standIn, for: circle, in: model)
        let scene = try XCTUnwrap(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        )
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        window.isHidden = false
        defer { window.isHidden = true }
        /// The card appears in a new gallery, as after a scroll back.
        func appear() {
            window.rootViewController = UIHostingController(rootView: FeedGallery(model: model))
        }

        appear()
        try await waitUntil { !pictures.requests.isEmpty && !model.shouldRetry(standIn, for: circle) }
        let firstRequests = pictures.requests.count

        // The network is back, but the wait is not over.
        pictures.itemLists = try [picture("a"): makeCover(.blue).image]
        appear()
        try await waitUntil { showsPicture(red: true, in: window.layer) }
        XCTAssertEqual(pictures.requests.count, firstRequests)

        pictures.now.addTimeInterval(ExploreCoverRetry.waits[0])
        appear()
        try await waitUntil { showsPicture(red: false, in: window.layer) }
        XCTAssertGreaterThan(pictures.requests.count, firstRequests)
    }

    /// Opens the gallery with `cover` on the card of a circle that lists
    /// `before`, then stores a generation in which it lists `after`.
    private func changePictures(
        from before: [String], to after: [String], showing cover: ExploreDecodedCover, _ pictures: CoverStub
    ) async throws -> UIWindow {
        let circle = try makeCircleWithPictures(before)
        let feed = FeedStub([1: try XCTUnwrap(circle.enrichment)])
        let model = ExploreModel(
            circles: [circle], selectedDay: 1, feedSource: feed.source, coverLoading: pictures.loading
        )
        await model.load()
        storeAtEverySize(cover, for: circle, in: model)
        let window = try makeWindow(FeedGallery(model: model))
        try await waitUntil { shows(cover, in: window.layer) }

        let changed = try after.isEmpty ? nil : makeCircleWithPictures(after).enrichment
        feed.store(changed.map { [1: $0] } ?? [:])
        try await waitUntil { model.visibleCircles.first?.preferredCoverURLs.count == after.count }
        return window
    }

    /// No other picture loads, so nothing covers the old one.
    func testAPictureThatTheCircleDoesNotListNowLeavesTheOpenGallery() async throws {
        // The item list is gone, another picture took its place, and the
        // second picture, which stood in for the first one, is gone.
        let changes: [(before: [String], after: [String], shown: String)] = [
            (["a"], [], "a"), (["a", "b"], ["b"], "a"), (["a", "b"], ["a"], "b"),
        ]
        for change in changes {
            let cover = try makeCover(.blue, source: .shinagaki(picture(change.shown)))
            let window = try await changePictures(
                from: change.before, to: change.after, showing: cover, CoverStub()
            )
            defer { window.isHidden = true }
            try await waitUntil { !shows(cover, in: window.layer) }
        }
    }

    func testABoothPictureTakesThePlaceOfAWithdrawnPicture() async throws {
        let pictures = CoverStub()
        pictures.booth = try XCTUnwrap(makeCover(.red).image.pngData())
        let cover = try makeCover(.blue, source: .shinagaki(picture("a")))
        let window = try await changePictures(from: ["a", "b"], to: ["b"], showing: cover, pictures)
        defer { window.isHidden = true }

        try await waitUntil { showsPicture(red: true, in: window.layer) }
        XCTAssertFalse(shows(cover, in: window.layer))
    }

    func testAPictureThatTheCircleStillListsStaysWhileANewOneLoads() async throws {
        let pictures = CoverStub()
        pictures.unanswered = try [picture("new")]
        let cover = try makeCover(.blue, source: .shinagaki(picture("a")))
        let window = try await changePictures(from: ["a"], to: ["new", "a"], showing: cover, pictures)
        defer { window.isHidden = true }

        try await waitUntil { !pictures.requests.isEmpty }
        XCTAssertTrue(shows(cover, in: window.layer))
    }

    func testAPictureThatTheCircleDoesNotListNowLeavesTheListCard() async throws {
        let changes: [(before: [String], after: [String], shown: String)] = [
            (["a"], [], "a"), (["a", "b"], ["b"], "a"), (["a", "b"], ["a"], "b"),
        ]
        for change in changes {
            let circle = try makeCircleWithPictures(change.before)
            var changed = circle
            changed.enrichment = try change.after.isEmpty ? nil : makeCircleWithPictures(change.after).enrichment
            let model = ExploreModel(circles: [circle], selectedDay: 1, coverLoading: CoverStub().loading)
            let size = ExploreArtworkPixelSize(width: 100, height: 140)
            try model.storeDecodedCover(
                makeCover(.blue, source: .shinagaki(picture(change.shown))),
                forKey: ExploreCircleArtwork.artworkKey(circle: circle, targetPixelSize: size)
            )
            let host = UIHostingController(
                rootView: ExploreCircleArtwork(circle: circle, model: model, targetPixelSize: size)
            )
            let window = try makeWindow(host)
            defer { window.isHidden = true }
            try await waitUntil { drawsBlue(in: window) }

            host.rootView = ExploreCircleArtwork(circle: changed, model: model, targetPixelSize: size)

            try await waitUntil { !drawsBlue(in: window) }
        }
    }

    func testAListCardAsksAgainForAPictureThatDidNotLoad() async throws {
        let pictures = CoverStub()
        pictures.booth = try XCTUnwrap(makeCover(.red).image.pngData())
        let circle = try makeCircleWithPictures()
        let model = ExploreModel(circles: [circle], selectedDay: 1, coverLoading: pictures.loading)
        let size = ExploreArtworkPixelSize(width: 100, height: 140)
        let key = ExploreCircleArtwork.artworkKey(circle: circle, targetPixelSize: size)
        func appear() throws -> UIWindow {
            try makeWindow(ExploreCircleArtwork(circle: circle, model: model, targetPixelSize: size))
        }

        let first = try appear()
        defer { first.isHidden = true }
        try await waitUntil { model.decodedCover(forKey: key, for: circle)?.source == .circle }
        XCTAssertEqual(pictures.requests.count, 1)

        pictures.itemLists = try [picture("a"): makeCover(.blue).image]
        pictures.now.addTimeInterval(ExploreCoverRetry.waits[0])
        let second = try appear()
        defer { second.isHidden = true }
        try await waitUntil { drawsBlue(in: second) }
        XCTAssertEqual(pictures.requests.count, 2)
        XCTAssertEqual(model.decodedCover(forKey: key, for: circle)?.source, try .shinagaki(picture("a")))
    }

    private func makeWindow(_ view: some View) throws -> UIWindow {
        try makeWindow(UIHostingController(rootView: view))
    }

    private func makeWindow(_ controller: UIViewController) throws -> UIWindow {
        let scene = try XCTUnwrap(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        )
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        window.rootViewController = controller
        window.isHidden = false
        return window
    }

    /// True when the middle of the window is blue on screen.
    private func drawsBlue(in window: UIWindow) -> Bool {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let drawn = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1), format: format).image { _ in
            window.drawHierarchy(
                in: window.bounds.offsetBy(dx: -window.bounds.midX, dy: -window.bounds.midY),
                afterScreenUpdates: true
            )
        }
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let image = drawn.cgImage else { return false }
        CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )?.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return pixel[2] > 180 && pixel[0] < 80
    }

    func testABoothPictureReplacesABoothPictureButNotAnItemList() throws {
        let circle = try makeCircleWithPictures()
        let url = try XCTUnwrap(circle.preferredCoverURL)
        let booth = makeCover(.red)
        XCTAssertTrue(booth.mayReplace(nil, for: circle))
        XCTAssertTrue(booth.mayReplace(.circle, for: circle))
        XCTAssertFalse(booth.mayReplace(.shinagaki(url), for: circle))
        XCTAssertTrue(makeCover(.blue, source: .shinagaki(url)).mayReplace(.shinagaki(url), for: circle))
    }

    func testAnItemListDoesNotKeepTheBackdropOfItsStandIn() throws {
        let key = UUID().uuidString
        let standIn = try XCTUnwrap(
            ExploreGalleryBackdrop.image(for: makeCover(.white), circleKey: key, aspectRatio: 0.7)
        )
        let itemList = try makeCover(.black, source: .shinagaki(picture("a")))
        let backdrop = try XCTUnwrap(ExploreGalleryBackdrop.image(for: itemList, circleKey: key, aspectRatio: 0.7))

        XCTAssertNotIdentical(backdrop, standIn)
        XCTAssertIdentical(ExploreGalleryBackdrop.image(for: itemList, circleKey: key, aspectRatio: 0.7), backdrop)
    }

    private func picture(_ name: String) throws -> URL {
        try XCTUnwrap(URL(string: "https://example.invalid/\(name).jpg"))
    }

    private func makeCircleWithPictures(_ names: [String] = ["a"]) throws -> ExploreCircle {
        try makeExploreCircle(
            id: 1, day: 1, genreID: 10, name: "Circle", penName: "Artist", description: "", tags: [],
            enrichment: makeEnrichment(
                postID: "a", handle: "circle", text: "Item list", date: Date(timeIntervalSince1970: 100),
                postConfidence: .high, placementConfidence: .high,
                media: names.map { try CatalogShinagakiMedia(kind: .photo, url: picture($0), previewURL: nil) }
            )
        )
    }

    /// True when a layer draws a picture that is red, or else blue. The
    /// pictures are encoded again on their way, so the color identifies them.
    private func showsPicture(red: Bool, in layer: CALayer) -> Bool {
        if let contents = layer.contents, CFGetTypeID(contents as CFTypeRef) == CGImage.typeID {
            var pixel = [UInt8](repeating: 0, count: 4)
            CGContext(
                data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )?.draw(contents as! CGImage, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            if red ? pixel[0] > 180 && pixel[2] < 80 : pixel[2] > 180 && pixel[0] < 80 { return true }
        }
        return (layer.sublayers ?? []).contains { showsPicture(red: red, in: $0) }
    }

    /// Puts a decoded cover in the model at every size that a card can ask
    /// for: a card is not always a whole number of points wide.
    private func storeAtEverySize(_ cover: ExploreDecodedCover, for circle: ExploreCircle, in model: ExploreModel) {
        for width in 1...1_300 {
            let whole = ExploreLayoutMetrics.artworkPixelSize(width: CGFloat(width), displayScale: 1)
            for height in [whole.height - 1, whole.height] {
                let size = ExploreArtworkPixelSize(width: width, height: height)
                model.storeDecodedCover(
                    cover, forKey: ExploreCircleArtwork.artworkKey(circle: circle, targetPixelSize: size)
                )
            }
        }
    }

    private func makeCover(_ color: UIColor, source: ExploreCoverSource = .circle) -> ExploreDecodedCover {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 2, height: 2)
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        return ExploreDecodedCover(image: image, source: source)
    }

    private func shows(_ cover: ExploreDecodedCover, in layer: CALayer) -> Bool {
        if let contents = layer.contents as AnyObject?, contents === cover.image.cgImage { return true }
        return (layer.sublayers ?? []).contains { shows(cover, in: $0) }
    }

    func testNewGenerationWithAFilterWaitsUntilTheTop() async throws {
        let feed = FeedStub([1: menu("a"), 2: menu("b")])
        let model = await makeFeedModel(feed, circles: [1: menu("a"), 2: menu("b")])
        model.shinagakiFilter = .available
        XCTAssertEqual(model.visibleCircles.map(\.id), [1, 2])
        model.resultsDidMove(toTop: false)

        // Circle 1 leaves the results and circle 3 comes into them.
        feed.store([2: menu("b"), 3: menu("c")])
        try await waitUntil { model.hasPendingFeedUpdate }
        XCTAssertEqual(model.visibleCircles.map(\.id), [1, 2])

        model.resultsDidMove(toTop: true)
        XCTAssertEqual(model.visibleCircles.map(\.id), [2, 3])
        XCTAssertEqual(model.shinagakiFilter, .available)
        XCTAssertFalse(model.hasPendingFeedUpdate)
    }

    func testAWithdrawnPictureLeavesItsCardWhileTheUpdateWaits() async throws {
        let circle = try makeCircleWithPictures(["a", "b"])
        let other = makeExploreCircle(
            id: 2, day: 1, genreID: 10, name: "Other", penName: "Artist", description: "", tags: []
        )
        let feed = FeedStub([1: try XCTUnwrap(circle.enrichment)])
        let model = ExploreModel(
            circles: [circle, other], selectedDay: 1, feedSource: feed.source, coverLoading: CoverStub().loading
        )
        await model.load()
        model.shinagakiFilter = .available
        let cover = try makeCover(.blue, source: .shinagaki(picture("a")))
        storeAtEverySize(cover, for: circle, in: model)
        let window = try makeWindow(FeedGallery(model: model))
        defer { window.isHidden = true }
        try await waitUntil { shows(cover, in: window.layer) }
        model.resultsDidMove(toTop: false)

        // One picture goes, and circle 2 would come into the results.
        let withOnePicture = try XCTUnwrap(makeCircleWithPictures(["b"]).enrichment)
        feed.store([1: withOnePicture, 2: menu("c")])
        let pictureB = try picture("b")
        try await waitUntil { model.visibleCircles.first?.preferredCoverURLs == [pictureB] }
        try await waitUntil { !shows(cover, in: window.layer) }
        XCTAssertEqual(model.visibleCircles.map(\.id), [1])
        XCTAssertTrue(model.hasPendingFeedUpdate)

        // The whole item list goes, so the card would leave the results.
        feed.store([2: menu("c")])
        try await waitUntil { model.visibleCircles.first?.preferredCoverURLs == [] }
        XCTAssertEqual(model.visibleCircles.map(\.id), [1])
        XCTAssertEqual(model.allCircles.first?.preferredCoverURLs, [])
        XCTAssertEqual(cardIDs(in: window), [1])
        XCTAssertTrue(model.hasPendingFeedUpdate)

        model.resultsDidMove(toTop: true)
        XCTAssertEqual(model.visibleCircles.map(\.id), [2])
    }

    func testNewGenerationWithASearchTextWaitsAndKeepsTheText() async throws {
        let feed = FeedStub([1: menu("a", text: "keychain")])
        let model = await makeFeedModel(feed, circles: [1: menu("a", text: "keychain")])
        model.searchQuery = "keychain"
        await model.waitForSearch()
        XCTAssertEqual(model.visibleCircles.map(\.id), [1])
        model.resultsDidMove(toTop: false)

        feed.store([1: menu("a", text: "keychain"), 3: menu("c", text: "keychain")])
        try await waitUntil { model.hasPendingFeedUpdate }
        XCTAssertEqual(model.visibleCircles.map(\.id), [1])

        model.resultsDidMove(toTop: true)
        XCTAssertEqual(Set(model.visibleCircles.map(\.id)), [1, 3])
        XCTAssertEqual(model.searchQuery, "keychain")
    }

    func testAFilterChangeDuringASearchFindsTheWaitingTexts() async throws {
        let feed = FeedStub([1: menu("a", text: "keychain")])
        let model = await makeFeedModel(feed, circles: [1: menu("a", text: "keychain")])
        model.searchQuery = "keychain"
        await model.waitForSearch()
        model.resultsDidMove(toTop: false)
        feed.store([1: menu("a", text: "keychain"), 3: menu("c", text: "keychain")])
        try await waitUntil { model.hasPendingFeedUpdate }

        model.shinagakiFilter = .available

        XCTAssertEqual(Set(model.visibleCircles.map(\.id)), [1, 3])
    }

    func testAnEmptySearchResultFillsAtOnce() async throws {
        let feed = FeedStub()
        let model = await makeFeedModel(feed)
        model.searchQuery = "keychain"
        await model.waitForSearch()
        XCTAssertTrue(model.visibleCircles.isEmpty)

        feed.store([2: menu("b", text: "keychain")])
        try await waitUntil { model.visibleCircles.map(\.id) == [2] }
    }

    func testASortChangeShowsAWaitingGeneration() async throws {
        let feed = FeedStub([1: menu("a")])
        let model = await makeFeedModel(feed, circles: [1: menu("a")])
        model.shinagakiFilter = .available
        model.resultsDidMove(toTop: false)
        feed.store([1: menu("a"), 2: menu("b")])
        try await waitUntil { model.hasPendingFeedUpdate }

        model.sort = .latestShinagaki

        XCTAssertEqual(Set(model.visibleCircles.map(\.id)), [1, 2])
        XCTAssertFalse(model.hasPendingFeedUpdate)
    }

    /// The filter gives another circle, so its card is new in the gallery.
    func testAGenerationThatArrivesInAnotherTabIsThereOnReturnToTheTop() async throws {
        let feed = FeedStub([1: menu("a")])
        let model = await makeFeedModel(feed, circles: [1: menu("a")])
        model.shinagakiFilter = .available
        let tabs = FeedTabs.Selection()
        let scene = try XCTUnwrap(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        )
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        window.rootViewController = UIHostingController(rootView: FeedTabs(model: model, selection: tabs))
        window.isHidden = false
        defer { window.isHidden = true }
        try await waitUntil { cardIDs(in: window) == [1] }

        tabs.tab = 1
        try await waitUntil { cardIDs(in: window).isEmpty }
        feed.store([1: menu("a"), 2: menu("b")])
        try await waitUntil { model.visibleCircles.map(\.id) == [1, 2] }
        tabs.tab = 0

        try await waitUntil { cardIDs(in: window) == [1, 2] }
    }

    /// The circles whose cards are on screen in the window.
    private func cardIDs(in window: UIWindow) -> Set<Int> {
        func views(in view: UIView) -> [UIView] { [view] + view.subviews.flatMap(views) }
        return Set(views(in: window).compactMap { $0 as? UICollectionView }
            .filter { $0.window != nil }
            .flatMap(\.visibleCells).filter { $0.alpha > 0 }
            .compactMap { $0.accessibilityIdentifier?.split(separator: "-").last.flatMap { Int($0) } })
    }

    func testAGenerationWithTheShownContentsDropsTheWaitingOne() async throws {
        let feed = FeedStub([1: menu("a")])
        let model = await makeFeedModel(feed, circles: [1: menu("a")])
        model.shinagakiFilter = .available
        model.resultsDidMove(toTop: false)
        feed.store([2: menu("b")])
        try await waitUntil { model.hasPendingFeedUpdate }

        feed.store([1: menu("a")])
        try await waitUntil { !model.hasPendingFeedUpdate }

        XCTAssertEqual(model.visibleCircles.map(\.id), [1])
    }

    func testNewTagsWaitUntilTheTop() async throws {
        let feed = FeedStub()
        let model = await makeFeedModel(feed)
        model.resultsDidMove(toTop: false)

        let tag = CatalogEnrichmentTag(
            termID: "cute", canonicalLabel: "Cute", kind: nil, provenance: [],
            matchedAlias: nil, evidenceLine: nil, mediaPath: nil, score: 1
        )
        feed.store([1: CatalogCircleEnrichment(posts: [], attendanceClaims: [], tags: [tag])])
        try await waitUntil { model.hasPendingFeedUpdate }
        XCTAssertTrue(model.tagFacets.isEmpty)

        model.resultsDidMove(toTop: true)
        XCTAssertEqual(model.tagFacets.map(\.name), ["Cute"])
    }

    func testCircleQueryDecodesDocumentedPaginationAndFlexibleIdentifiers() throws {
        let response = try JSONDecoder().decode(
            CirclemsAPI.CircleQueryResponse.self,
            from: Data(
                """
                {
                  "status": "success",
                  "response": {
                    "count": "2",
                    "maxcount": 2,
                    "list": [
                      { "updateId": "101", "tag": "Action,Cute" },
                      { "updateId": 102, "tag": null }
                    ]
                  }
                }
                """.utf8
            )
        )

        XCTAssertEqual(response.response.count, 2)
        XCTAssertEqual(response.response.maxCount, 2)
        XCTAssertEqual(response.response.list.map(\.updateId), [101, 102])
        XCTAssertEqual(response.response.list.first?.tag, "Action,Cute")
    }

    private var fixtures: [ExploreCircle] {
        [
            makeExploreCircle(
                id: 1,
                day: 1,
                genreID: 10,
                name: "First Circle",
                penName: "Artist One",
                description: "Illustration books",
                tags: ["Action"]
            ),
            makeExploreCircle(
                id: 2,
                day: 1,
                genreID: 10,
                name: "Second Circle",
                penName: "Artist Two",
                description: "Character goods",
                tags: ["Cute"]
            ),
            makeExploreCircle(
                id: 3,
                day: 1,
                genreID: 20,
                name: "Third Circle",
                penName: "Engineer",
                description: "Robots and hardware",
                tags: ["Robots"]
            ),
            makeExploreCircle(
                id: 4,
                day: 2,
                genreID: 10,
                name: "Fourth Circle",
                penName: "Day Two Artist",
                description: "Day two only",
                tags: ["Action"]
            ),
        ]
    }

    private var enrichedFixtures: [ExploreCircle] {
        [
            makeExploreCircle(
                id: 1,
                day: 1,
                genreID: 10,
                name: "First Circle",
                penName: "Artist One",
                description: "Illustration books",
                tags: ["Action"],
                enrichment: makeEnrichment(
                    postID: "older",
                    handle: "older_handle",
                    text: "お品書き",
                    date: Date(timeIntervalSince1970: 100),
                    postConfidence: .medium,
                    placementConfidence: .high
                )
            ),
            makeExploreCircle(
                id: 2,
                day: 1,
                genreID: 10,
                name: "Second Circle",
                penName: "Artist Two",
                description: "Character goods",
                tags: ["Cute"],
                enrichment: makeEnrichment(
                    postID: "newer",
                    handle: "rare_handle",
                    text: "限定アクキーあります",
                    date: Date(timeIntervalSince1970: 200),
                    postConfidence: .high,
                    placementConfidence: .high
                )
            ),
            makeExploreCircle(
                id: 3,
                day: 1,
                genreID: 20,
                name: "Third Circle",
                penName: "Engineer",
                description: "Robots and hardware",
                tags: ["Robots"]
            ),
        ]
    }

    /// Three circles on day 1, with these item lists at the first load.
    private func makeFeedModel(
        _ feed: FeedStub,
        circles enrichments: [Int: CatalogCircleEnrichment] = [:]
    ) async -> ExploreModel {
        let model = ExploreModel(
            circles: (1...3).map {
                makeExploreCircle(
                    id: $0, day: 1, genreID: 10, name: "Circle \($0)", penName: "Artist",
                    description: "Description", tags: [], enrichment: enrichments[$0]
                )
            },
            selectedDay: 1,
            feedSource: feed.source
        )
        await model.load()
        return model
    }

    private func menu(_ id: String, text: String = "Item list") -> CatalogCircleEnrichment {
        makeEnrichment(
            postID: id, handle: "circle", text: text, date: Date(timeIntervalSince1970: 100),
            postConfidence: .high, placementConfidence: .high
        )
    }

    private func makeExploreCircle(
        id: Int,
        day: Int,
        genreID: Int,
        name: String,
        penName: String,
        description: String,
        tags: [String],
        enrichment: CatalogCircleEnrichment? = nil,
        blockName: String = "A",
        spaceNumber: Int? = nil,
        spaceNoSub: Int = 0,
        hallName: String? = nil,
        xHandles: [String] = []
    ) -> ExploreCircle {
        ExploreCircle(
            circle: CirclemsDataSchema.ComiketCircleWC(
                comiketNo: 108,
                id: id,
                pageNo: 1,
                cutIndex: id,
                day: day,
                blockId: id,
                spaceNo: spaceNumber ?? id,
                spaceNoSub: spaceNoSub,
                genreId: genreID,
                circleName: name,
                circleKana: nil,
                penName: penName,
                bookName: nil,
                url: nil,
                mailAddr: nil,
                description: description,
                memo: nil,
                updateId: id + 100,
                updateData: nil,
                circlems: nil,
                rss: nil,
                updateFlag: nil
            ),
            genreName: genreID == 10 ? "Animation" : "Technology",
            blockName: blockName,
            tags: tags,
            enrichment: enrichment,
            hallName: hallName,
            xHandles: xHandles
        )
    }

    private func makeBookmark(
        color: BookmarkColor,
        publicCircleID: Int = 1_001,
        catalogCircleID: Int = 1,
        modifiedAt: Date = Date(timeIntervalSince1970: 1_000)
    ) -> MapBookmark {
        MapBookmark(
            eventNumber: 108,
            publicCircleID: publicCircleID,
            catalogCircleID: catalogCircleID,
            updateID: catalogCircleID + 100,
            day: 1,
            mapID: 1,
            tableID: .init(blockID: 1, spaceNumber: 1),
            subspace: 0,
            color: color,
            memo: color == .memoOnly ? "memo without favorite" : "",
            modifiedAt: modifiedAt,
            syncState: .pendingUpsert
        )
    }

    // A generous deadline: the loop returns as soon as the condition holds,
    // and a loaded simulator can take longer than a few hundred milliseconds.
    private func waitUntil(
        timeout: Duration = .seconds(5),
        condition: @MainActor () -> Bool
    ) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while !condition() {
            guard clock.now < deadline else {
                XCTFail("Timed out waiting for Explore to reflect the favorite mutation")
                return
            }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    private func makeEnrichment(
        postID: String,
        handle: String,
        text: String,
        ocrSearchText: String? = nil,
        date: Date,
        postConfidence: CatalogConfidence,
        placementConfidence: CatalogConfidence,
        media: [CatalogShinagakiMedia] = [],
        tags: [CatalogEnrichmentTag] = [],
        directTags: [CatalogEnrichmentTag] = [],
        attendanceClaims: [CatalogAttendanceClaim] = []
    ) -> CatalogCircleEnrichment {
        CatalogCircleEnrichment(
            posts: [CatalogShinagakiPost(
                id: postID,
                postURL: URL(string: "https://x.com/\(handle)/status/\(postID)")!,
                text: text,
                ocrSearchText: ocrSearchText,
                createdAt: date,
                authorHandle: handle,
                authorName: nil,
                authorBio: nil,
                authorProfileImageURL: nil,
                media: media,
                tags: tags,
                postConfidence: postConfidence,
                placementConfidence: placementConfidence,
                matchScore: 75,
                matchReasons: []
            )],
            attendanceClaims: attendanceClaims,
            tags: directTags
        )
    }

    private func makeAttendanceClaim(
        id: String,
        status: CatalogAttendanceStatus
    ) -> CatalogAttendanceClaim {
        CatalogAttendanceClaim(
            id: id,
            status: status,
            confidence: .high,
            reasons: [],
            policyID: "test",
            postURL: URL(string: "https://x.com/test/status/\(id)")!,
            text: id,
            createdAt: Date(timeIntervalSince1970: 100),
            authorHandle: "test",
            authorName: nil,
            matchingPolicyID: "test",
            matchScore: 100,
            matchReasons: [],
            provenance: [],
            matchedCircleProvenance: []
        )
    }

    private func makeImageData(width: Int, height: Int) throws -> Data {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let context = try XCTUnwrap(
            CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        context.setFillColor(
            CGColor(
                red: 0.2,
                green: 0.6,
                blue: 0.9,
                alpha: 1
            )
        )
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try XCTUnwrap(context.makeImage())
        let data = NSMutableData()
        let destination = try XCTUnwrap(
            CGImageDestinationCreateWithData(
                data,
                UTType.png.identifier as CFString,
                1,
                nil
            )
        )
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func imagePixelSize(from data: Data) throws -> ExploreArtworkPixelSize {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let properties = try XCTUnwrap(
            CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        )
        return ExploreArtworkPixelSize(
            width: try XCTUnwrap(properties[kCGImagePropertyPixelWidth] as? Int),
            height: try XCTUnwrap(properties[kCGImagePropertyPixelHeight] as? Int)
        )
    }
}

/// The stored feed of a test: `store` is a download that stored a generation.
@MainActor
private final class FeedStub {
    private var enrichments: [Int: CatalogCircleEnrichment]
    private let generations: AsyncStream<Int>
    private let continuation: AsyncStream<Int>.Continuation
    private var generation = 0

    init(_ enrichments: [Int: CatalogCircleEnrichment] = [:]) {
        self.enrichments = enrichments
        (generations, continuation) = AsyncStream.makeStream(of: Int.self)
    }

    var source: ExploreFeedSource {
        ExploreFeedSource(generations: { self.generations }, enrichments: { (self.generation, self.enrichments) })
    }

    func store(_ enrichments: [Int: CatalogCircleEnrichment]) {
        self.enrichments = enrichments
        generation += 1
        continuation.yield(generation)
    }
}

private struct FeedGallery: View {
    let model: ExploreModel

    var body: some View {
        ExploreGalleryCollection(
            circles: model.visibleCircles, model: model, favoriteColorLabels: [:],
            onSelect: { _ in }, onLongPress: { _ in }, headerLayoutVersion: 0
        ) { EmptyView() }
    }
}

private struct FeedTabs: View {
    @MainActor
    @Observable
    final class Selection {
        var tab = 0
    }

    let model: ExploreModel
    @Bindable var selection: Selection

    var body: some View {
        TabView(selection: $selection.tab) {
            Tab("Explore", systemImage: "square.grid.2x2", value: 0) { FeedGallery(model: model) }
            Tab("Other", systemImage: "map", value: 1) { Text("Other") }
        }
    }
}

/// The network and the clock of a test. A picture that is not in `itemLists`
/// does not load.
@MainActor
private final class CoverStub {
    var itemLists: [URL: UIImage] = [:]
    /// Pictures whose requests stay open.
    var unanswered: Set<URL> = []
    var booth: Data?
    var now = Date(timeIntervalSince1970: 0)
    private(set) var requests: [URL] = []

    var loading: ExploreCoverLoading {
        ExploreCoverLoading(
            now: { self.now },
            itemListPicture: { url, _ in
                self.requests.append(url)
                if self.unanswered.contains(url) { try? await Task.sleep(for: .seconds(60)) }
                return self.itemLists[url]
            },
            boothPicture: { _ in self.booth }
        )
    }
}
