import Foundation
import ImageIO
import Observation
import UIKit
import UniformTypeIdentifiers

enum ExploreLayout: String, CaseIterable, Identifiable, Sendable {
    case gallery
    case list

    var id: Self { self }

    var title: String {
        switch self {
        case .gallery: String(localized: "Gallery")
        case .list: String(localized: "List")
        }
    }

    var systemImage: String {
        switch self {
        case .gallery: "square.grid.2x2"
        case .list: "list.bullet"
        }
    }
}

enum ExploreSort: String, CaseIterable, Identifiable, Sendable {
    case catalog
    case latestShinagaki

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .catalog: "Catalog order"
        case .latestShinagaki: "Latest item lists"
        }
    }

    var systemImage: String {
        switch self {
        case .catalog: "map"
        case .latestShinagaki: "clock.badge"
        }
    }
}

enum ExploreShinagakiFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case available
    case highConfidence

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .all: "All circles"
        case .available: "Has item list"
        case .highConfidence: "High-confidence item list"
        }
    }

    /// The one-line choice title in the filter sheet, where the field title
    /// ("Item list") already gives the context.
    var choiceTitle: LocalizedStringResource {
        switch self {
        case .all: "All"
        case .available: "Has item list"
        case .highConfidence: "High confidence"
        }
    }
}

enum ExploreFavoriteFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case saved
    case notSaved

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .all: "All circles"
        case .saved: "Favorites only"
        case .notSaved: "Not in favorites"
        }
    }

    /// The one-line choice title in the filter sheet.
    var choiceTitle: LocalizedStringResource {
        switch self {
        case .all: "All"
        case .saved: "Favorites only"
        case .notSaved: "Not in favorites"
        }
    }
}

enum ExploreAttendanceFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case attending
    case withdrawn

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .all: "All attendance states"
        case .attending: "Attendance confirmed"
        case .withdrawn: "Withdrawn circles"
        }
    }

    /// The one-line choice title in the filter sheet.
    var choiceTitle: LocalizedStringResource {
        switch self {
        case .all: "All"
        case .attending: "Confirmed"
        case .withdrawn: "Withdrawn"
        }
    }
}

enum ExploreSpaceFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case combinedAB
    case singleSpace

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .all: "All space types"
        case .combinedAB: "A+B circles"
        case .singleSpace: "Single-space circles"
        }
    }

    /// The one-line choice title in the filter sheet.
    var choiceTitle: LocalizedStringResource {
        switch self {
        case .all: "All"
        case .combinedAB: "A+B"
        case .singleSpace: "Single space"
        }
    }
}

/// One filter input that currently narrows Explore results. The toolbar badge,
/// the removable chips above the results and the filter sheet's Clear button
/// all derive from the same list, so they cannot disagree about what is active.
enum ExploreActiveFilterKind: Hashable, Sendable {
    case genre
    case tag
    case discoveryTerm(String)
    case shinagaki
    case saved
    case favoriteColors
    case attendance
    case space
}

struct ExploreActiveFilter: Identifiable, Equatable, Sendable {
    let kind: ExploreActiveFilterKind
    let title: String
    let systemImage: String

    var id: ExploreActiveFilterKind { kind }
}

struct ExploreArtworkPixelSize: Hashable, Sendable {
    let width: Int
    let height: Int

    init(width: Int, height: Int) {
        self.width = max(width, 1)
        self.height = max(height, 1)
    }

    var cacheKey: String {
        "\(width)x\(height)"
    }
}

struct ExploreCoverCandidate: Sendable {
    let data: Data
    let targetCoverage: Double

    init(data: Data, targetCoverage: Double) {
        self.data = data
        self.targetCoverage = targetCoverage.isFinite
            ? max(targetCoverage, 0)
            : 0
    }

    var coversTarget: Bool {
        targetCoverage >= 1
    }
}

enum ExploreCoverSource: Equatable, Sendable {
    /// The item list picture at this address.
    case shinagaki(URL)
    /// The booth picture.
    case circle

    /// True for an item list picture that the circle does not list now. A
    /// card must not keep it, also when no other picture loads.
    func isWithdrawn(from circle: ExploreCircle) -> Bool {
        switch self {
        case .shinagaki(let url): !circle.preferredCoverURLs.contains(url)
        case .circle: false
        }
    }
}

struct ExploreResolvedCover: Equatable, Sendable {
    let data: Data
    let source: ExploreCoverSource
}

/// A cover that a card already decoded for display. See
/// `ExploreModel.decodedCover(forKey:for:)`.
final class ExploreDecodedCover {
    let image: UIImage
    let source: ExploreCoverSource

    init(image: UIImage, source: ExploreCoverSource) {
        self.image = image
        self.source = source
    }

    /// The decoded bitmap size in bytes, for the cache's cost limit.
    var cost: Int {
        let scale = image.scale
        return Int(image.size.width * scale * image.size.height * scale * 4)
    }

    /// True for a booth picture that is shown because the item list picture
    /// of the circle did not load.
    func isStandIn(for circle: ExploreCircle) -> Bool {
        source == .circle && circle.preferredCoverURL != nil
    }

    /// False for a stand-in when the card already shows an item list picture
    /// of the circle.
    func mayReplace(_ shown: ExploreCoverSource?, for circle: ExploreCircle) -> Bool {
        shown == nil || shown == .circle || !isStandIn(for: circle)
    }
}

/// When a picture that did not load can be asked for again. The wait grows
/// with each failure, so a dead address causes few requests. It stays short
/// enough for a phone that had no connection for some minutes.
struct ExploreCoverRetry {
    static let waits: [TimeInterval] = [30, 120]

    private var failures: [URL: (count: Int, last: Date)] = [:]

    func mayLoad(_ url: URL, at now: Date) -> Bool {
        guard let failure = failures[url] else { return true }
        let wait = Self.waits[min(failure.count, Self.waits.count) - 1]
        return now.timeIntervalSince(failure.last) >= wait
    }

    /// Two cards that asked at the same time give one failure.
    mutating func recordFailure(_ url: URL, at now: Date) {
        guard mayLoad(url, at: now) else { return }
        failures[url] = ((failures[url]?.count ?? 0) + 1, now)
    }

    mutating func recordSuccess(_ url: URL) {
        failures[url] = nil
    }
}

/// Where the pictures of the cards come from. Tests replace it.
@MainActor
struct ExploreCoverLoading {
    var now: () -> Date = { Date() }
    var itemListPicture: (URL, CGSize) async -> UIImage? = { url, size in
        await RemoteImagePipeline.image(for: url, category: .shinagaki, targetPixelSize: size)
    }
    /// For a model without a catalog.
    var boothPicture: (ExploreCircle) async -> Data? = { _ in nil }
}

struct ExploreCircle: Identifiable, Sendable {
    let circle: CirclemsDataSchema.ComiketCircleWC
    var memberCircles: [CirclemsDataSchema.ComiketCircleWC] = []
    let genreName: String?
    let blockName: String
    var tags: [String]
    var enrichment: CatalogCircleEnrichment? = nil
    /// The catalog hall name ("西12", "東123") when the catalog layout knows
    /// it. It adds the hall direction to `spaceLabel`.
    var hallName: String? = nil
    var xHandles: [String] = []

    var hallDirection: BigSightVenue.Direction? {
        hallName.flatMap(BigSightVenue.direction(matching:))
    }

    var id: Int { circle.id }
    var circles: [CirclemsDataSchema.ComiketCircleWC] {
        memberCircles.isEmpty ? [circle] : memberCircles
    }
    var isCombinedAB: Bool { circles.count == 2 }
    var day: Int { circle.day ?? 0 }
    var genreID: Int? { circle.genreId }

    var displayName: String {
        circle.circleName?.nilIfBlank ?? String(localized: "Unnamed circle")
    }

    var penName: String? {
        circle.penName?.nilIfBlank
    }

    var description: String? {
        circle.description?.nilIfBlank
    }

    /// The short space address, "West あ01a", in the same format as map
    /// search. Without a known hall it falls back to the bare code "あ01a".
    var spaceLabel: String {
        spaceAddress?.formatted(.short) ?? blockName
    }

    /// The bare space code, "あ01a", for cards too narrow for the hall.
    var spaceCode: String {
        spaceAddress?.spaceCode ?? blockName
    }

    private var spaceAddress: ComiketSpaceAddress? {
        guard let number = circle.spaceNo, number > 0 else { return nil }
        return ComiketSpaceAddress(
            day: day,
            hallName: hallName ?? "",
            blockName: blockName,
            spaceNumber: number,
            subspace: circle.spaceNoSub == 1 ? 1 : 0,
            isCombinedAB: isCombinedAB
        )
    }

    /// The item lists of all spaces of one card. Two spaces of one circle
    /// often share a post.
    static func enrichment(
        of memberCircles: [CirclemsDataSchema.ComiketCircleWC],
        in enrichments: [Int: CatalogCircleEnrichment]
    ) -> CatalogCircleEnrichment? {
        let memberEnrichments = memberCircles.compactMap { enrichments[$0.id] }
        guard !memberEnrichments.isEmpty else { return nil }
        var seen: Set<String> = []
        return CatalogCircleEnrichment(
            posts: memberEnrichments.flatMap(\.posts).filter { seen.insert($0.id).inserted },
            attendanceClaims: memberEnrichments.flatMap(\.attendanceClaims),
            tags: memberEnrichments.flatMap(\.tags)
        )
    }

    var preferredCoverURLs: [URL] {
        guard let enrichment else { return [] }

        var urls: [URL] = []
        var seen: Set<URL> = []
        for media in enrichment.posts.lazy.flatMap(\.media) where media.kind != .video {
            for url in [media.previewURL, media.url].compactMap({ $0 })
                where seen.insert(url).inserted
            {
                urls.append(url)
            }
        }
        return urls
    }

    var preferredCoverURL: URL? {
        preferredCoverURLs.first
    }

    var hasShinagaki: Bool {
        enrichment?.posts.isEmpty == false
    }

    var searchableText: String {
        [
            circle.circleName,
            circle.circleKana,
            circle.penName,
            circle.bookName,
            circle.description,
            genreName,
            blockName,
            xHandles.isEmpty ? nil : xHandles.joined(separator: " "),
            tags.joined(separator: " "),
            enrichment?.searchableText,
        ]
        .compactMap { $0 }
        .joined(separator: "\n")
    }

    var ocrSearchableText: String {
        enrichment?.ocrSearchableText ?? ""
    }
}

struct ExploreGenreFacet: Identifiable, Equatable {
    let id: Int
    let name: String
    let count: Int
}

struct ExploreTagFacet: Identifiable, Equatable {
    var id: String { name }
    let name: String
    let count: Int
}

private struct ExploreSearchDocument: Sendable {
    let circleID: Int
    let day: Int
    let direction: BigSightVenue.Direction?
    let blockName: String
    let spaceNumber: Int?
    let subspace: Int
    let isCombinedAB: Bool
    let primaryText: String
    let ocrText: String

    init(circle: ExploreCircle) {
        circleID = circle.id
        day = circle.day
        direction = circle.hallDirection
        blockName = circle.blockName
        spaceNumber = (circle.circle.spaceNo ?? 0) > 0 ? circle.circle.spaceNo : nil
        subspace = circle.circle.spaceNoSub == 1 ? 1 : 0
        isCombinedAB = circle.isCombinedAB
        primaryText = JapaneseSearchNormalizer.normalize(circle.searchableText)
        ocrText = JapaneseSearchNormalizer.normalize(circle.ocrSearchableText)
    }

    func matchesSpace(code: ComiketSpaceCodeQuery, ignoringCase: Bool) -> Bool {
        (code.day == nil || code.day == day)
            && (code.direction == nil || direction == nil || direction == code.direction)
            && spaceNumber == code.spaceNumber
            && (code.subspace == nil || code.subspace == subspace || isCombinedAB)
            && code.matches(blockName: blockName, ignoringCase: ignoringCase)
    }
}

private struct ExploreSearchResult: Sendable {
    let scoresByCircleID: [Int: Int]
    let hasKeywords: Bool
}

private enum ExploreSearchEngine {
    static func search(
        documents: [ExploreSearchDocument],
        query: String
    ) -> ExploreSearchResult? {
        guard !Task.isCancelled else { return nil }
        guard let prepared = prepareQuery(query) else {
            return ExploreSearchResult(scoresByCircleID: [:], hasKeywords: false)
        }
        guard let scores = scoreSlice(
            documents: documents[...],
            spaceCode: prepared.spaceCode,
            exactBlockDays: exactBlockDays(for: prepared.spaceCode, in: documents),
            keywordsWithUTF8: prepared.keywordsWithUTF8
        ) else { return nil }
        return ExploreSearchResult(scoresByCircleID: scores, hasKeywords: true)
    }

    static func searchConcurrently(
        documents: [ExploreSearchDocument],
        query: String
    ) async -> ExploreSearchResult? {
        guard !Task.isCancelled else { return nil }
        guard documents.count >= 4_096 else {
            return search(documents: documents, query: query)
        }
        guard let prepared = prepareQuery(query) else {
            return ExploreSearchResult(scoresByCircleID: [:], hasKeywords: false)
        }
        let exactDays = exactBlockDays(for: prepared.spaceCode, in: documents)
        guard !Task.isCancelled else { return nil }
        let workerCount = min(max(ProcessInfo.processInfo.activeProcessorCount, 2), 6)
        let chunkSize = (documents.count + workerCount - 1) / workerCount
        let spaceCode = prepared.spaceCode
        let keywordsWithUTF8 = prepared.keywordsWithUTF8
        let merged = await withTaskGroup(of: [Int: Int]?.self) { group -> [Int: Int]? in
            var start = 0
            while start < documents.count {
                let end = min(start + chunkSize, documents.count)
                let slice = documents[start..<end]
                group.addTask {
                    scoreSlice(
                        documents: slice,
                        spaceCode: spaceCode,
                        exactBlockDays: exactDays,
                        keywordsWithUTF8: keywordsWithUTF8
                    )
                }
                start = end
            }
            var result: [Int: Int] = [:]
            result.reserveCapacity(min(documents.count, 256))
            for await partial in group {
                guard let partial, !Task.isCancelled else {
                    group.cancelAll()
                    return nil
                }
                for (circleID, score) in partial {
                    result[circleID] = score
                }
            }
            return result
        }
        guard let merged, !Task.isCancelled else { return nil }
        return ExploreSearchResult(scoresByCircleID: merged, hasKeywords: true)
    }

    private struct PreparedQuery: Sendable {
        let spaceCode: ComiketSpaceCodeQuery?
        let keywordsWithUTF8: [(String, [UInt8])]
    }

    private static func prepareQuery(_ query: String) -> PreparedQuery? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let spaceCode = ComiketSpaceCodeQuery.parse(trimmed)
        let keywords = JapaneseSearchNormalizer.normalizedTerms(in: trimmed)
        guard !keywords.isEmpty || spaceCode != nil else { return nil }
        return PreparedQuery(
            spaceCode: spaceCode,
            keywordsWithUTF8: keywords.map { ($0, Array($0.utf8)) }
        )
    }

    private static func exactBlockDays(
        for spaceCode: ComiketSpaceCodeQuery?,
        in documents: [ExploreSearchDocument]
    ) -> Set<Int> {
        guard let code = spaceCode else { return [] }
        var days: Set<Int> = []
        for document in documents where document.matchesSpace(code: code, ignoringCase: false) {
            if Task.isCancelled { return [] }
            days.insert(document.day)
        }
        return days
    }

    private static func scoreSlice(
        documents: ArraySlice<ExploreSearchDocument>,
        spaceCode: ComiketSpaceCodeQuery?,
        exactBlockDays: Set<Int>,
        keywordsWithUTF8: [(String, [UInt8])]
    ) -> [Int: Int]? {
        var scoresByCircleID: [Int: Int] = [:]
        scoresByCircleID.reserveCapacity(min(documents.count, 256))
        for document in documents {
            guard !Task.isCancelled else { return nil }

            let spaceScore: Int
            if let code = spaceCode {
                if document.matchesSpace(code: code, ignoringCase: false) {
                    spaceScore = 1_000
                } else if !exactBlockDays.contains(document.day),
                    document.matchesSpace(code: code, ignoringCase: true)
                {
                    spaceScore = 500
                } else {
                    spaceScore = 0
                }
            } else {
                spaceScore = 0
            }

            var keywordScore = keywordsWithUTF8.isEmpty ? -1 : 0
            for (keyword, keywordUTF8) in keywordsWithUTF8 {
                if JapaneseSearchNormalizer.containsNormalizedTerm(
                    keyword,
                    utf8: keywordUTF8,
                    in: document.primaryText
                ) {
                    keywordScore += 100
                } else if JapaneseSearchNormalizer.containsNormalizedTerm(
                    keyword,
                    utf8: keywordUTF8,
                    in: document.ocrText
                ) {
                    keywordScore += 1
                } else {
                    keywordScore = -1
                    break
                }
            }

            if spaceScore > 0 || keywordScore >= 0 {
                scoresByCircleID[document.circleID] = spaceScore + max(keywordScore, 0)
            }
        }
        return scoresByCircleID
    }
}

/// Where Explore gets the item lists that arrive after its first load.
@MainActor
struct ExploreFeedSource {
    /// A value for each new generation that a download stores.
    let generations: () async -> AsyncStream<Int>?
    /// The stored item lists by catalog circle ID. It starts no request.
    let enrichments: () async -> (generation: Int, values: [Int: CatalogCircleEnrichment])
}

/// All circles with the item lists of a later generation, made off the main
/// thread and ready to show.
private struct ExploreFeedUpdate: Sendable {
    let circles: [ExploreCircle]
    let searchDocuments: [ExploreSearchDocument]
    let changesTags: Bool

    /// Nil when no circle changes. `searchDocuments` has one document for
    /// each circle, in the same order.
    init?(
        circles: [ExploreCircle],
        searchDocuments: [ExploreSearchDocument],
        enrichments: [Int: CatalogCircleEnrichment]
    ) {
        var newCircles = circles
        var newDocuments = searchDocuments
        var changesCircles = false
        var changesTags = false
        for index in circles.indices {
            let enrichment = ExploreCircle.enrichment(
                of: circles[index].circles, in: enrichments
            )
            guard enrichment != circles[index].enrichment else { continue }
            changesCircles = true
            newCircles[index].enrichment = enrichment
            newCircles[index].tags = enrichment?.tagLabels ?? []
            if newCircles[index].tags != circles[index].tags { changesTags = true }
            newDocuments[index] = ExploreSearchDocument(circle: newCircles[index])
        }
        guard changesCircles else { return nil }
        self.circles = newCircles
        self.searchDocuments = newDocuments
        self.changesTags = changesTags
    }
}

@MainActor
@Observable
final class ExploreModel {
    enum TagState: Equatable {
        case idle
        case loading
        case ready
        case unavailable(String)
    }

    var layout: ExploreLayout = .gallery
    /// The gallery column count the attendee pinched to, keyed by the
    /// default column count of the width it was chosen at, so an iPhone
    /// choice does not carry over to a wide iPad window. It outlives the
    /// gallery view, so the list layout or an empty result keeps it.
    @ObservationIgnored var galleryColumnChoices: [Int: Int] = [:]
    var searchQuery = "" {
        didSet {
            guard searchQuery != oldValue else { return }
            scheduleSearch()
        }
    }
    var selectedGenreID: Int? {
        didSet {
            guard selectedGenreID != oldValue else { return }
            recomputeVisibleCirclesAfterFilterChange()
        }
    }
    var selectedTag: String? {
        didSet {
            guard selectedTag != oldValue else { return }
            recomputeVisibleCirclesAfterFilterChange()
        }
    }
    var selectedDiscoveryTermIDs: Set<String> = [] {
        didSet {
            guard selectedDiscoveryTermIDs != oldValue else { return }
            recomputeVisibleCirclesAfterFilterChange()
        }
    }
    var discoveryMatchMode: ExploreDiscoveryMatchMode = .any {
        didSet {
            guard discoveryMatchMode != oldValue else { return }
            recomputeVisibleCirclesAfterFilterChange()
        }
    }
    var sort: ExploreSort = .catalog {
        didSet {
            guard sort != oldValue else { return }
            recomputeVisibleCirclesAfterFilterChange()
        }
    }
    var shinagakiFilter: ExploreShinagakiFilter = .all {
        didSet {
            guard shinagakiFilter != oldValue else { return }
            recomputeVisibleCirclesAfterFilterChange()
        }
    }
    var favoriteFilter: ExploreFavoriteFilter = .all {
        didSet {
            guard favoriteFilter != oldValue else { return }
            recomputeVisibleCirclesAfterFilterChange()
        }
    }
    var selectedFavoriteColors: Set<BookmarkColor> = [] {
        didSet {
            guard selectedFavoriteColors != oldValue else { return }
            recomputeVisibleCirclesAfterFilterChange()
        }
    }
    var attendanceFilter: ExploreAttendanceFilter = .all {
        didSet {
            guard attendanceFilter != oldValue else { return }
            recomputeVisibleCirclesAfterFilterChange()
        }
    }
    var spaceFilter: ExploreSpaceFilter = .all {
        didSet {
            guard spaceFilter != oldValue else { return }
            recomputeVisibleCirclesAfterFilterChange()
        }
    }

    private(set) var selectedDay: Int
    private(set) var allCircles: [ExploreCircle] = []
    private(set) var visibleCircles: [ExploreCircle] = []
    private(set) var selectedDayCircleCount = 0
    private(set) var genreFacets: [ExploreGenreFacet] = []
    private(set) var tagFacets: [ExploreTagFacet] = []
    private(set) var shinagakiCircleCount = 0
    private(set) var highConfidenceShinagakiCircleCount = 0
    /// The most-used tags for the selected day, shown as one-tap shortcuts.
    private(set) var discoveryTerms: [ExploreDiscoveryTerm] = []
    /// Every tag for the selected day, for the filter sheet's tag list. Both
    /// lists share `selectedDiscoveryTermIDs`, the only multi-tag state.
    private(set) var allDiscoveryTerms: [ExploreDiscoveryTerm] = []
    private(set) var isDiscoveryLoading = false
    private(set) var isLoading = false
    /// False until the first load finishes. Before `load()` starts,
    /// `isLoading` is still false and there are no circles, so a view must
    /// check this too, or it shows "No circles found" for a moment.
    private(set) var hasLoaded = false
    private(set) var tagState: TagState = .idle
    private(set) var bookmarksByCatalogCircleID: [Int: MapBookmark] = [:]

    @ObservationIgnored private let dataSource: CirclemsDataSource?
    @ObservationIgnored private let userPlanStore: (any UserPlanStoring)?
    @ObservationIgnored private let eventNumber: Int?
    @ObservationIgnored private let fixtureCircles: [ExploreCircle]?
    @ObservationIgnored private let fixedTag: String?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var bookmarkUpdatesTask: Task<Void, Never>?
    @ObservationIgnored private let coverLoading: ExploreCoverLoading
    @ObservationIgnored private var coverRetry = ExploreCoverRetry()
    @ObservationIgnored private let feedSource: ExploreFeedSource?
    @ObservationIgnored private var feedTask: Task<Void, Never>?
    /// A later generation that would add, remove or move cards while the
    /// attendee is in the middle of the results. It waits for
    /// `showPendingFeedUpdate()`.
    @ObservationIgnored private var pendingFeed: (update: ExploreFeedUpdate, search: ExploreSearchResult?, generation: Int)?
    /// True while the results rest at their top.
    @ObservationIgnored private(set) var isAtTopOfResults = true
    @ObservationIgnored private var discoveryIndex = ExploreDiscoveryIndex.empty
    @ObservationIgnored private var discoveryRevision = 0
    @ObservationIgnored private var discoveryTask: Task<Void, Never>?
    @ObservationIgnored private var searchDocuments: [ExploreSearchDocument] = []
    @ObservationIgnored private var searchScoresByCircleID: [Int: Int] = [:]
    @ObservationIgnored private var hasActiveSearch = false
    @ObservationIgnored private var searchRevision = 0
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var loadRevision = 0
    @ObservationIgnored private var isClearingFilters = false
    @ObservationIgnored private let artworkLoader: CircleDetailArtworkLoader?
    @ObservationIgnored private let imageCache = NSCache<NSNumber, NSData>()
    @ObservationIgnored private let coverThumbnailCache = NSCache<NSString, NSData>()
    /// Covers that cards already decoded and drew. See `decodedCover(forKey:for:)`.
    @ObservationIgnored private let decodedCoverCache = NSCache<NSString, ExploreDecodedCover>()

    init(
        dataSource: CirclemsDataSource,
        selectedDay: Int,
        selectedTag: String? = nil
    ) {
        self.dataSource = dataSource
        coverLoading = ExploreCoverLoading()
        userPlanStore = dataSource.userPlanStore
        eventNumber = dataSource.comiket.number
        feedSource = ExploreFeedSource(
            generations: { await dataSource.storedFeedGenerations() },
            enrichments: { await dataSource.circleEnrichmentSnapshot(refreshesFeed: false) }
        )
        fixtureCircles = nil
        fixedTag = selectedTag
        self.selectedDay = selectedDay
        self.selectedTag = selectedTag
        artworkLoader = CircleDetailArtworkLoader()
        imageCache.totalCostLimit = 48 * 1_024 * 1_024
        coverThumbnailCache.totalCostLimit = 12 * 1_024 * 1_024
        // About two screens of gallery cards, so a day switch and back
        // finds the first day's visible covers.
        decodedCoverCache.totalCostLimit = 32 * 1_024 * 1_024
    }

    deinit {
        loadTask?.cancel()
        discoveryTask?.cancel()
        searchTask?.cancel()
        bookmarkUpdatesTask?.cancel()
        feedTask?.cancel()
    }

    init(
        circles: [ExploreCircle],
        selectedDay: Int,
        userPlanStore: (any UserPlanStoring)? = nil,
        eventNumber: Int? = nil,
        feedSource: ExploreFeedSource? = nil,
        coverLoading: ExploreCoverLoading? = nil
    ) {
        dataSource = nil
        self.coverLoading = coverLoading ?? ExploreCoverLoading()
        self.feedSource = feedSource
        self.userPlanStore = userPlanStore
        self.eventNumber = eventNumber
        fixtureCircles = circles
        fixedTag = nil
        self.selectedDay = selectedDay
        artworkLoader = nil
        imageCache.totalCostLimit = 48 * 1_024 * 1_024
        coverThumbnailCache.totalCostLimit = 12 * 1_024 * 1_024
        // About two screens of gallery cards, so a day switch and back
        // finds the first day's visible covers.
        decodedCoverCache.totalCostLimit = 32 * 1_024 * 1_024
    }

    var catalogDataSource: CirclemsDataSource? {
        dataSource
    }

    /// True on a tag page, where one tag scopes every result.
    var hasFixedTag: Bool {
        fixedTag != nil
    }

    /// True until the circles are in: the first load has not finished, or a
    /// load is running with nothing to show yet. Views show the skeleton
    /// while this is true and the empty state only after it.
    var isAwaitingCircles: Bool {
        allCircles.isEmpty && (isLoading || !hasLoaded)
    }

    var isResolvingFixedTag: Bool {
        guard fixedTag != nil else { return false }
        switch tagState {
        case .idle, .loading: return true
        case .ready, .unavailable: return false
        }
    }

    func load() async {
        guard !hasLoaded else { return }

        if let loadTask {
            await loadTask.value
            return
        }

        let bookmarkUpdates: AsyncStream<UInt64>? = if let userPlanStore, let eventNumber {
            await userPlanStore.bookmarkUpdates(eventNumber: eventNumber)
        } else {
            nil
        }

        // Before the first read, so no generation is missed between the two.
        let feedGenerations = await feedSource?.generations()

        let task = Task<Void, Never> { [weak self] in
            guard let self else { return }
            await self.performLoad()
        }
        loadTask = task
        await task.value
        loadTask = nil
        if let bookmarkUpdates {
            observeBookmarkUpdates(bookmarkUpdates)
        }
        if let feedGenerations {
            observeFeedGenerations(feedGenerations)
        }
    }

    private func performLoad() async {
        guard !hasLoaded else { return }
        let trace = Workflow(.explore)
        trace.phase("explore.fetch")
        defer {
            trace.finish(Task.isCancelled ? .cancelled : (hasLoaded ? .ready : .interrupted),
                         [.circles: allCircles.count, .results: visibleCircles.count])
        }
        loadRevision += 1
        let revision = loadRevision
        isLoading = true
        defer {
            if revision == loadRevision {
                isLoading = false
            }
        }

        if let fixtureCircles {
            let worker = Task.detached(priority: .userInitiated) {
                await Self.buildFixtureCirclesAndSearchDocuments(fixtureCircles)
            }
            let loaded = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard let (loadedAllCircles, loadedDocuments) = loaded,
                  !Task.isCancelled,
                  revision == loadRevision
            else { return }
            allCircles = loadedAllCircles
            searchDocuments = loadedDocuments
            if let userPlanStore, let eventNumber {
                applyBookmarks(
                    (try? await userPlanStore.allBookmarks(eventNumber: eventNumber)) ?? []
                )
            }
            tagState = .ready
            recomputeFacetsAndCircles()
            scheduleSearch()
            hasLoaded = true
            return
        }

        guard let dataSource else {
            return
        }

        async let loadedCircles = dataSource.getCircles()
        async let loadedGenres = dataSource.getGenres()
        async let loadedExtensions = dataSource.getCircleExtensions()
        async let loadedEnrichments = dataSource.getCircleEnrichments()
        async let loadedBookmarks = try? dataSource.userPlanStore.allBookmarks(
            eventNumber: dataSource.comiket.number
        )
        let (circles, genres, extensions, enrichments, bookmarks) = await (
            loadedCircles,
            loadedGenres,
            loadedExtensions,
            loadedEnrichments,
            loadedBookmarks
        )
        guard !Task.isCancelled, revision == loadRevision else { return }

        let genrePairs: [(Int, String)] = genres.compactMap { genre in
            guard let name = genre.name?.nilIfBlank else { return nil }
            return (genre.id, name)
        }
        let genresByID = Dictionary(uniqueKeysWithValues: genrePairs)
        let blocksByID = Dictionary(uniqueKeysWithValues: dataSource.comiket.blocks.map {
            ($0.externalBlockId, $0.name)
        })
        let hallNamesByBlockID = await Self.hallNamesByBlockID(
            circles: circles,
            dataSource: dataSource
        )
        guard !Task.isCancelled, revision == loadRevision else { return }
        trace.phase("explore.index")
        let index = Workflow(.index, [.circles: circles.count])
        index.phase("index.queue")
        let worker = Task.detached(priority: .userInitiated) {
            await Self.buildCirclesAndSearchDocuments(
                trace: index,
                circles: circles,
                extensions: extensions,
                genresByID: genresByID,
                blocksByID: blocksByID,
                enrichments: enrichments,
                hallNamesByBlockID: hallNamesByBlockID
            )
        }
        let loaded = await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
        guard let (loadedAllCircles, loadedDocuments) = loaded,
              !Task.isCancelled,
              revision == loadRevision
        else { return }
        trace.phase("explore.facets")
        allCircles = loadedAllCircles
        searchDocuments = loadedDocuments
        applyBookmarks(bookmarks ?? [])
        recomputeFacetsAndCircles()
        scheduleSearch()
        hasLoaded = true
        isLoading = false
        tagState = .ready
    }

    func select(day: Int) {
        guard selectedDay != day else { return }
        adoptPendingFeedUpdate()
        selectedDay = day
        selectedDiscoveryTermIDs = []
        recomputeFacetsAndCircles()
    }

    func bookmark(for circle: ExploreCircle) -> MapBookmark? {
        guard !circle.memberCircles.isEmpty else {
            return bookmarksByCatalogCircleID[circle.circle.id]
        }

        var newestBookmark: MapBookmark?
        for memberCircle in circle.memberCircles {
            guard let bookmark = bookmarksByCatalogCircleID[memberCircle.id] else {
                continue
            }
            if let newestBookmark,
               newestBookmark.modifiedAt >= bookmark.modifiedAt
            {
                continue
            }
            newestBookmark = bookmark
        }
        return newestBookmark
    }

    func refreshUserPlan() async {
        guard let userPlanStore,
              let eventNumber,
              let bookmarks = try? await userPlanStore.allBookmarks(eventNumber: eventNumber)
        else { return }

        applyBookmarks(bookmarks)
        recomputeVisibleCircles()
    }

    private func observeBookmarkUpdates(_ updates: AsyncStream<UInt64>) {
        guard bookmarkUpdatesTask == nil else { return }
        bookmarkUpdatesTask = Task { [weak self] in
            for await _ in updates {
                guard !Task.isCancelled, let self else { return }
                await self.refreshUserPlan()
            }
        }
    }

    private func observeFeedGenerations(_ generations: AsyncStream<Int>) {
        guard feedTask == nil else { return }
        feedTask = Task { [weak self] in
            for await _ in generations {
                guard !Task.isCancelled, let self else { return }
                await self.readStoredFeed()
            }
        }
    }

    /// Reads the generation that a download stored. The work for all circles
    /// is off the main thread.
    private func readStoredFeed() async {
        guard hasLoaded, let feedSource else { return }
        let (generation, enrichments) = await feedSource.enrichments()
        let update = await Task.detached(priority: .userInitiated) { [allCircles, searchDocuments] in
            ExploreFeedUpdate(
                circles: allCircles, searchDocuments: searchDocuments, enrichments: enrichments
            )
        }.value
        guard let update else {
            // The newest generation is what the screen already shows.
            pendingFeed = nil
            return
        }
        // The attendee can type while the search runs.
        var query: String
        var search: ExploreSearchResult?
        repeat {
            query = searchQuery
            search = query.isEmpty ? nil : await Task.detached(priority: .userInitiated) { [query] in
                await ExploreSearchEngine.searchConcurrently(documents: update.searchDocuments, query: query)
            }.value
            guard !Task.isCancelled else { return }
        } while query != searchQuery

        pendingFeed = (update, search, generation)
        // The same cards in the same places change in place at any scroll
        // position. Tags add a section above the cards and lines to the rows.
        if isAtTopOfResults || visibleCircles.isEmpty
            || (!update.changesTags && matches(in: update.circles, search: search).map(\.id)
                == visibleCircles.map(\.id))
        {
            showPendingFeedUpdate()
        } else {
            removeWithdrawnPictures(notIn: update.circles)
        }
    }

    /// The cards keep their places and all other contents while an update
    /// waits. `allCircles` changes too, because a bookmark change makes the
    /// visible circles again from it.
    private func removeWithdrawnPictures(notIn newer: [ExploreCircle]) {
        var changed: [Int: CatalogCircleEnrichment] = [:]
        for (circle, newerCircle) in zip(allCircles, newer) {
            changed[circle.id] = circle.enrichment?.removingPictures(notIn: newerCircle.enrichment)
        }
        guard !changed.isEmpty else { return }
        func removingPictures(from circles: [ExploreCircle]) -> [ExploreCircle] {
            circles.map { circle in
                guard let enrichment = changed[circle.id] else { return circle }
                var circle = circle
                circle.enrichment = enrichment
                return circle
            }
        }
        allCircles = removingPictures(from: allCircles)
        visibleCircles = removingPictures(from: visibleCircles)
    }

    var hasPendingFeedUpdate: Bool { pendingFeed != nil }

    /// The results came to rest at their top, or left it.
    func resultsDidMove(toTop isAtTop: Bool) {
        isAtTopOfResults = isAtTop
        if isAtTop { showPendingFeedUpdate() }
    }

    /// Shows a generation that waited, when no card can move under a finger.
    private func showPendingFeedUpdate() {
        guard hasPendingFeedUpdate else { return }
        adoptPendingFeedUpdate()
        recomputeVisibleCircles()
    }

    /// Takes the circles of a waiting generation. The caller computes the
    /// visible circles.
    private func adoptPendingFeedUpdate() {
        guard let (update, search, generation) = pendingFeed else { return }
        pendingFeed = nil
        Telemetry.shared.record(.applied, .applied, [.changed: update.changesTags ? 1 : 0, .generation: generation])
        allCircles = update.circles
        searchDocuments = update.searchDocuments
        if let search {
            // A search over the old texts must not replace this result.
            searchRevision += 1
            searchTask?.cancel()
            searchScoresByCircleID = search.scoresByCircleID
            hasActiveSearch = search.hasKeywords
        }
        if update.changesTags {
            recomputeFacets()
        } else {
            countItemListsForSelectedDay()
        }
    }

    private func applyBookmarks(_ bookmarks: [MapBookmark]) {
        bookmarksByCatalogCircleID = bookmarks.reduce(into: [:]) { result, bookmark in
            guard bookmark.isFavorite else { return }
            if let existing = result[bookmark.catalogCircleID],
               existing.modifiedAt >= bookmark.modifiedAt {
                return
            } else {
                result[bookmark.catalogCircleID] = bookmark
            }
        }
    }

    var activeFilters: [ExploreActiveFilter] {
        var filters: [ExploreActiveFilter] = []
        if let selectedGenreID {
            filters.append(ExploreActiveFilter(
                kind: .genre,
                title: genreFacets.first { $0.id == selectedGenreID }?.name
                    ?? String(localized: "Genre"),
                systemImage: "theatermasks"
            ))
        }
        // A tag page's own tag is its scope, not a removable filter.
        if fixedTag == nil, let selectedTag {
            filters.append(ExploreActiveFilter(
                kind: .tag,
                title: selectedTag,
                systemImage: "tag"
            ))
        }
        for term in allDiscoveryTerms where selectedDiscoveryTermIDs.contains(term.id) {
            filters.append(ExploreActiveFilter(
                kind: .discoveryTerm(term.id),
                title: term.title,
                systemImage: "tag"
            ))
        }
        if shinagakiFilter != .all {
            filters.append(ExploreActiveFilter(
                kind: .shinagaki,
                title: String(localized: shinagakiFilter.title),
                systemImage: "doc.richtext"
            ))
        }
        if favoriteFilter != .all {
            filters.append(ExploreActiveFilter(
                kind: .saved,
                title: String(localized: favoriteFilter.title),
                systemImage: "star"
            ))
        }
        if !selectedFavoriteColors.isEmpty {
            filters.append(ExploreActiveFilter(
                kind: .favoriteColors,
                title: BookmarkColor.selectableColors
                    .filter { selectedFavoriteColors.contains($0) }
                    .map { String(localized: $0.displayName) }
                    .formatted(.list(type: .or)),
                systemImage: "paintbrush.pointed"
            ))
        }
        if attendanceFilter != .all {
            filters.append(ExploreActiveFilter(
                kind: .attendance,
                title: String(localized: attendanceFilter.title),
                systemImage: "person.2.crop.square.stack"
            ))
        }
        if spaceFilter != .all {
            filters.append(ExploreActiveFilter(
                kind: .space,
                title: String(localized: spaceFilter.title),
                systemImage: "square.grid.2x2"
            ))
        }
        return filters
    }

    func clear(_ filter: ExploreActiveFilterKind) {
        switch filter {
        case .genre: selectedGenreID = nil
        case .tag: selectedTag = fixedTag
        case .discoveryTerm(let termID): selectedDiscoveryTermIDs.remove(termID)
        case .shinagaki: shinagakiFilter = .all
        case .saved: favoriteFilter = .all
        case .favoriteColors: selectedFavoriteColors = []
        case .attendance: attendanceFilter = .all
        case .space: spaceFilter = .all
        }
    }

    func clearFilters() {
        isClearingFilters = true
        defer {
            isClearingFilters = false
            recomputeVisibleCirclesAfterFilterChange()
        }

        selectedGenreID = nil
        selectedTag = fixedTag
        selectedDiscoveryTermIDs = []
        shinagakiFilter = .all
        favoriteFilter = .all
        selectedFavoriteColors = []
        attendanceFilter = .all
        spaceFilter = .all
    }

    func toggleDiscoveryTerm(_ termID: String) {
        if selectedDiscoveryTermIDs.contains(termID) {
            selectedDiscoveryTermIDs.remove(termID)
        } else {
            selectedDiscoveryTermIDs.insert(termID)
        }
    }

    func waitForDiscoveryIndex() async {
        await discoveryTask?.value
    }

    func waitForSearch() async {
        await searchTask?.value
    }

    func imageData(for circle: ExploreCircle) async -> Data? {
        let cacheKey = NSNumber(value: circle.id)
        if let cached = imageCache.object(forKey: cacheKey) {
            return cached as Data
        }

        guard let dataSource else { return await coverLoading.boothPicture(circle) }
        let databaseImage = await dataSource.getCircleImage(circleId: circle.id)
        let imageData: Data?

        if let databaseImage {
            imageData = databaseImage
        } else {
            let details = await dataSource.getCircleDetails(circleID: circle.id)
            imageData = await artworkLoader?.bestImageData(
                publicCircleID: details.extensionRecord?.WCId,
                updateID: circle.circle.updateId,
                fallback: nil
            )
        }

        if let imageData {
            imageCache.setObject(
                imageData as NSData,
                forKey: cacheKey,
                cost: imageData.count
            )
        }
        return imageData
    }

    /// The cover a card already showed for `key`, ready to draw.
    ///
    /// A card that SwiftUI builds again (a day switch, a filter change,
    /// scrolling back) reads this synchronously, so it draws its artwork in
    /// its first frame. Without it, every new card showed the grey loading
    /// fill for a few frames and then the same artwork: a flash across the
    /// whole grid.
    ///
    /// The key names the first picture of the circle. The cover can show a
    /// later one, which the circle may not list any more.
    func decodedCover(forKey key: String, for circle: ExploreCircle) -> ExploreDecodedCover? {
        guard let cover = decodedCoverCache.object(forKey: key as NSString),
              !cover.source.isWithdrawn(from: circle)
        else { return nil }
        return cover
    }

    func storeDecodedCover(_ cover: ExploreDecodedCover, forKey key: String) {
        decodedCoverCache.setObject(cover, forKey: key as NSString, cost: cover.cost)
    }

    /// True when the card shows `cover` only because the item list picture
    /// did not load, and it is time to ask for that picture again.
    func shouldRetry(_ cover: ExploreDecodedCover, for circle: ExploreCircle) -> Bool {
        guard cover.isStandIn(for: circle) else { return false }
        let now = coverLoading.now()
        return circle.preferredCoverURLs.contains { coverRetry.mayLoad($0, at: now) }
    }

    func fullCoverImage(for circle: ExploreCircle) async -> UIImage? {
        for url in circle.preferredCoverURLs {
            guard !Task.isCancelled else { return nil }
            if let image = await RemoteImagePipeline.image(
                for: url,
                category: .shinagaki
            ) {
                return image
            }
        }
        guard let data = await imageData(for: circle), !Task.isCancelled else { return nil }
        return UIImage(data: data)
    }

    func coverImage(
        for circle: ExploreCircle,
        targetPixelSize: ExploreArtworkPixelSize
    ) async -> ExploreResolvedCover? {
        guard !Task.isCancelled else { return nil }

        return await Self.resolveCoverImage(
            shinagakiURLs: circle.preferredCoverURLs,
            loadShinagaki: { coverURL in
                await self.thumbnailData(
                    from: coverURL,
                    cacheKey: "shinagaki-\(coverURL.absoluteString)-\(targetPixelSize.cacheKey)",
                    targetPixelSize: targetPixelSize
                )
            },
            loadCircleCover: {
                await self.circleCoverImageData(
                    for: circle,
                    targetPixelSize: targetPixelSize
                )
            }
        )
    }

    static func resolveCoverImage(
        shinagakiURLs: [URL],
        loadShinagaki: (URL) async -> ExploreCoverCandidate?,
        loadCircleCover: () async -> Data?
    ) async -> ExploreResolvedCover? {
        var bestUndersizedShinagaki: (candidate: ExploreCoverCandidate, url: URL)?
        for url in shinagakiURLs {
            guard !Task.isCancelled else { return nil }
            if let candidate = await loadShinagaki(url) {
                if candidate.coversTarget {
                    return ExploreResolvedCover(
                        data: candidate.data,
                        source: .shinagaki(url)
                    )
                }
                if candidate.targetCoverage
                    > (bestUndersizedShinagaki?.candidate.targetCoverage ?? -Double.infinity)
                {
                    bestUndersizedShinagaki = (candidate, url)
                }
            }
        }

        guard !Task.isCancelled else { return nil }
        if let bestUndersizedShinagaki {
            return ExploreResolvedCover(
                data: bestUndersizedShinagaki.candidate.data,
                source: .shinagaki(bestUndersizedShinagaki.url)
            )
        }
        return await loadCircleCover().map {
            ExploreResolvedCover(data: $0, source: .circle)
        }
    }

    static func resolveCoverImageData(
        shinagakiURLs: [URL],
        loadShinagaki: (URL) async -> ExploreCoverCandidate?,
        loadCircleCover: () async -> Data?
    ) async -> Data? {
        await resolveCoverImage(
            shinagakiURLs: shinagakiURLs,
            loadShinagaki: loadShinagaki,
            loadCircleCover: loadCircleCover
        )?.data
    }

    private func circleCoverImageData(
        for circle: ExploreCircle,
        targetPixelSize: ExploreArtworkPixelSize
    ) async -> Data? {
        let cacheKey = "circle-\(circle.id)-\(targetPixelSize.cacheKey)" as NSString
        if let cached = coverThumbnailCache.object(forKey: cacheKey) {
            return cached as Data
        }

        guard let sourceData = await imageData(for: circle),
              !Task.isCancelled,
              let thumbnailData = await Self.downsampledThumbnailData(
                  from: sourceData,
                  targetPixelSize: targetPixelSize
              ),
              !Task.isCancelled
        else { return nil }

        coverThumbnailCache.setObject(
            thumbnailData as NSData,
            forKey: cacheKey,
            cost: thumbnailData.count
        )
        return thumbnailData
    }

    private func thumbnailData(
        from url: URL,
        cacheKey: String,
        targetPixelSize: ExploreArtworkPixelSize
    ) async -> ExploreCoverCandidate? {
        guard !Task.isCancelled else { return nil }

        let cacheKey = cacheKey as NSString
        if let cached = coverThumbnailCache.object(forKey: cacheKey) {
            let data = cached as Data
            return ExploreCoverCandidate(
                data: data,
                targetCoverage: Self.targetCoverage(
                    of: data,
                    for: targetPixelSize
                )
            )
        }

        guard coverRetry.mayLoad(url, at: coverLoading.now()) else { return nil }
        let image = await coverLoading.itemListPicture(
            url, CGSize(width: targetPixelSize.width, height: targetPixelSize.height)
        )
        var encoded: Data?
        if let image, !Task.isCancelled {
            encoded = await RemoteImagePipeline.encodedPNGData(for: image)
        }
        // A card that went away cancels its load. That is not a failure.
        guard !Task.isCancelled else { return nil }
        guard let thumbnailData = encoded else {
            coverRetry.recordFailure(url, at: coverLoading.now())
            return nil
        }
        coverRetry.recordSuccess(url)

        coverThumbnailCache.setObject(
            thumbnailData as NSData,
            forKey: cacheKey,
            cost: thumbnailData.count
        )
        return ExploreCoverCandidate(
            data: thumbnailData,
            targetCoverage: Self.targetCoverage(
                of: thumbnailData,
                for: targetPixelSize
            )
        )
    }

    nonisolated static func downsampledThumbnailData(
        from data: Data,
        targetPixelSize: ExploreArtworkPixelSize
    ) async -> Data? {
        guard !data.isEmpty else { return nil }

        let task = Task.detached(priority: .userInitiated) { () throws -> Data? in
            try Task.checkCancellation()
            guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
                return nil
            }
            guard let sourcePixelSize = sourcePixelSize(from: source) else {
                return nil
            }
            let maximumPixelDimension = thumbnailMaximumPixelDimension(
                sourcePixelSize: sourcePixelSize,
                targetPixelSize: targetPixelSize
            )

            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maximumPixelDimension,
            ]
            guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(
                source,
                0,
                options as CFDictionary
            ) else { return nil }
            try Task.checkCancellation()

            let output = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(
                output,
                UTType.jpeg.identifier as CFString,
                1,
                nil
            ) else { return nil }
            CGImageDestinationAddImage(
                destination,
                thumbnail,
                [
                    kCGImageDestinationLossyCompressionQuality: 0.88,
                ] as CFDictionary
            )
            guard CGImageDestinationFinalize(destination) else { return nil }
            try Task.checkCancellation()
            return output as Data
        }

        return await withTaskCancellationHandler {
            try? await task.value
        } onCancel: {
            task.cancel()
        }
    }

    nonisolated static func thumbnailMaximumPixelDimension(
        sourcePixelSize: ExploreArtworkPixelSize,
        targetPixelSize: ExploreArtworkPixelSize
    ) -> Int {
        let scale = max(
            Double(targetPixelSize.width) / Double(sourcePixelSize.width),
            Double(targetPixelSize.height) / Double(sourcePixelSize.height)
        )
        let requiredMaximum = Int(ceil(
            Double(max(sourcePixelSize.width, sourcePixelSize.height)) * scale
        ))
        return min(
            max(requiredMaximum, 1),
            max(sourcePixelSize.width, sourcePixelSize.height)
        )
    }

    private nonisolated static func sourcePixelSize(
        from source: CGImageSource
    ) -> ExploreArtworkPixelSize? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
                as? [CFString: Any],
              let rawWidth = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let rawHeight = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              rawWidth > 0,
              rawHeight > 0
        else { return nil }

        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        if 5...8 ~= orientation {
            return ExploreArtworkPixelSize(width: rawHeight, height: rawWidth)
        }
        return ExploreArtworkPixelSize(width: rawWidth, height: rawHeight)
    }

    private nonisolated static func targetCoverage(
        of data: Data,
        for targetPixelSize: ExploreArtworkPixelSize
    ) -> Double {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let pixelSize = sourcePixelSize(from: source)
        else { return 0 }
        return min(
            Double(pixelSize.width) / Double(targetPixelSize.width),
            Double(pixelSize.height) / Double(targetPixelSize.height)
        )
    }

    private func recomputeFacetsAndCircles() {
        recomputeFacets()
        recomputeVisibleCircles()
    }

    private func countItemListsForSelectedDay() {
        var shinagakiCount = 0
        var highConfidenceCount = 0
        for circle in allCircles where circle.day == selectedDay {
            if circle.hasShinagaki { shinagakiCount += 1 }
            if circle.enrichment?.hasHighConfidencePost == true { highConfidenceCount += 1 }
        }
        shinagakiCircleCount = shinagakiCount
        highConfidenceShinagakiCircleCount = highConfidenceCount
    }

    private func recomputeFacets() {
        var dayCount = 0
        var shinagakiCount = 0
        var highConfidenceCount = 0
        var genreCounts: [Int: (name: String, count: Int)] = [:]
        var tagCounts: [String: Int] = [:]
        var hasAnyTags = false
        var discoveryDocuments: [ExploreDiscoveryDocument] = []
        discoveryDocuments.reserveCapacity(allCircles.count)

        for circle in allCircles where circle.day == selectedDay {
            dayCount += 1
            if circle.hasShinagaki { shinagakiCount += 1 }
            if circle.enrichment?.hasHighConfidencePost == true { highConfidenceCount += 1 }
            if let id = circle.genreID, let name = circle.genreName {
                if let existing = genreCounts[id] {
                    genreCounts[id] = (existing.name, existing.count + 1)
                } else {
                    genreCounts[id] = (name, 1)
                }
            }
            if !circle.tags.isEmpty {
                hasAnyTags = true
                for tag in circle.tags {
                    tagCounts[tag, default: 0] += 1
                }
            }
            discoveryDocuments.append(
                ExploreDiscoveryDocument(circleID: circle.id, tags: circle.tags)
            )
        }

        selectedDayCircleCount = dayCount
        shinagakiCircleCount = shinagakiCount
        highConfidenceShinagakiCircleCount = highConfidenceCount

        genreFacets = genreCounts.map { id, entry in
            ExploreGenreFacet(id: id, name: entry.name, count: entry.count)
        }
        .sorted {
            if $0.count != $1.count { return $0.count > $1.count }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }

        tagFacets = tagCounts.map { name, count in
            ExploreTagFacet(name: name, count: count)
        }
        .sorted {
            if $0.count != $1.count { return $0.count > $1.count }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }

        if let selectedGenreID, !genreFacets.contains(where: { $0.id == selectedGenreID }) {
            self.selectedGenreID = nil
        }
        if fixedTag == nil,
           let selectedTag,
           !tagFacets.contains(where: { $0.name == selectedTag })
        {
            self.selectedTag = nil
        }
        scheduleDiscoveryRebuild(documents: discoveryDocuments, hasTags: hasAnyTags)
    }

    private func recomputeVisibleCirclesAfterFilterChange() {
        guard !isClearingFilters else { return }
        // The cards change places now, so a waiting generation can come too.
        adoptPendingFeedUpdate()
        recomputeVisibleCircles()
    }

    private func recomputeVisibleCircles() {
        visibleCircles = matches(
            in: allCircles,
            search: hasActiveSearch
                ? ExploreSearchResult(scoresByCircleID: searchScoresByCircleID, hasKeywords: true)
                : nil
        )
        if visibleCircles.isEmpty { isAtTopOfResults = true }
    }

    /// The circles of the selected day that match every filter and the
    /// search, in the selected order.
    private func matches(
        in circles: [ExploreCircle],
        search: ExploreSearchResult?
    ) -> [ExploreCircle] {
        let scoresByCircleID = search?.hasKeywords == true ? search?.scoresByCircleID : nil
        let needsBookmark = favoriteFilter != .all || !selectedFavoriteColors.isEmpty
        let filteredCircles = circles.filter { circle in
            guard circle.day == selectedDay else { return false }
            if let selectedGenreID, circle.genreID != selectedGenreID { return false }
            if let selectedTag, !circle.tags.contains(selectedTag) { return false }
            switch shinagakiFilter {
            case .all:
                break
            case .available where !circle.hasShinagaki:
                return false
            case .highConfidence where circle.enrichment?.hasHighConfidencePost != true:
                return false
            default:
                break
            }
            if needsBookmark {
                let bookmark = bookmark(for: circle)
                switch favoriteFilter {
                case .all:
                    break
                case .saved where bookmark == nil:
                    return false
                case .notSaved where bookmark != nil:
                    return false
                default:
                    break
                }
                if !selectedFavoriteColors.isEmpty {
                    guard let bookmark,
                          selectedFavoriteColors.contains(bookmark.color)
                    else { return false }
                }
            }
            switch attendanceFilter {
            case .all:
                break
            case .attending where circle.enrichment?.attendanceClaims.contains(where: {
                $0.status == .attending && [.high, .medium].contains($0.confidence)
            }) != true:
                return false
            case .withdrawn where circle.enrichment?.withdrawalClaims.isEmpty != false:
                return false
            default:
                break
            }
            switch spaceFilter {
            case .all:
                break
            case .combinedAB where !circle.isCombinedAB:
                return false
            case .singleSpace where circle.isCombinedAB:
                return false
            default:
                break
            }
            if !selectedDiscoveryTermIDs.isEmpty {
                switch discoveryMatchMode {
                case .any:
                    guard selectedDiscoveryTermIDs.contains(where: {
                        discoveryIndex.circleIDsByTermID[$0]?.contains(circle.id) == true
                    }) else { return false }
                case .all:
                    guard selectedDiscoveryTermIDs.allSatisfy({
                        discoveryIndex.circleIDsByTermID[$0]?.contains(circle.id) == true
                    }) else { return false }
                }
            }
            return scoresByCircleID == nil || scoresByCircleID?[circle.id] != nil
        }

        if sort == .catalog, scoresByCircleID == nil {
            return filteredCircles
        }

        return filteredCircles.sorted { lhs, rhs in
            if let scoresByCircleID {
                let lhsScore = scoresByCircleID[lhs.id] ?? 0
                let rhsScore = scoresByCircleID[rhs.id] ?? 0
                if lhsScore != rhsScore { return lhsScore > rhsScore }
            }

            switch sort {
            case .catalog:
                return Self.catalogOrder(lhs, rhs)
            case .latestShinagaki:
                let lhsDate = lhs.enrichment?.latestPostDate ?? .distantPast
                let rhsDate = rhs.enrichment?.latestPostDate ?? .distantPast
                if lhsDate != rhsDate { return lhsDate > rhsDate }
                return Self.catalogOrder(lhs, rhs)
            }
        }
    }

    private func scheduleSearch() {
        adoptPendingFeedUpdate()
        searchRevision += 1
        let revision = searchRevision
        searchTask?.cancel()

        guard !searchQuery.isEmpty else {
            searchScoresByCircleID = [:]
            hasActiveSearch = false
            recomputeVisibleCircles()
            return
        }

        let documents = searchDocuments
        let query = searchQuery
        searchTask = Task { [documents, query, revision] in
            do {
                try await Task.sleep(for: .milliseconds(120))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }

            let start = ContinuousClock.now
            let worker = Task.detached(priority: .userInitiated) {
                await ExploreSearchEngine.searchConcurrently(documents: documents, query: query)
            }
            let result = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled,
                  revision == searchRevision,
                  let result
            else { return }

            searchScoresByCircleID = result.scoresByCircleID
            hasActiveSearch = result.hasKeywords
            recomputeVisibleCircles()
            if result.hasKeywords {
                Telemetry.shared.record(.search, visibleCircles.isEmpty ? .empty : .ready,
                                        [.results: visibleCircles.count], elapsed: start.duration(to: .now))
            }
        }
    }

    private func scheduleDiscoveryRebuild(documents: [ExploreDiscoveryDocument], hasTags: Bool) {
        discoveryRevision += 1
        let revision = discoveryRevision
        discoveryTask?.cancel()

        // A day without tags has no popular tags to build: the demo and App
        // Review catalogs ship without enrichment. Settle the empty result at
        // once. A loading state here showed the "Popular tags" skeleton for
        // a moment on every load and day switch, then removed it, so the
        // grid jumped down and back.
        guard hasTags else {
            discoveryTask = nil
            discoveryIndex = .empty
            allDiscoveryTerms = []
            discoveryTerms = []
            // Its didSet refreshes the results when a selection is dropped.
            selectedDiscoveryTermIDs = []
            isDiscoveryLoading = false
            return
        }

        isDiscoveryLoading = true
        discoveryTask = Task { [documents] in
            let index = await Task.detached(priority: .userInitiated) {
                ExploreDiscoveryIndexBuilder.build(from: documents, tagLimit: .max)
            }.value
            guard !Task.isCancelled, revision == discoveryRevision else { return }

            discoveryIndex = index
            allDiscoveryTerms = index.terms
            discoveryTerms = Array(
                index.terms.prefix(ExploreDiscoveryIndexBuilder.popularTagLimit)
            )
            selectedDiscoveryTermIDs.formIntersection(index.terms.map(\.id))
            isDiscoveryLoading = false
            recomputeVisibleCircles()
        }
    }

    /// Resolves each block's hall from the catalog layout. A block sits in
    /// one hall, so one sample circle per block is enough, and the query stays
    /// a few hundred rows instead of one per circle.
    private static func hallNamesByBlockID(
        circles: [CirclemsDataSchema.ComiketCircleWC],
        dataSource: CirclemsDataSource
    ) async -> [Int: String] {
        let catalog: (any MapCatalog)? = dataSource.mapCatalog
        guard let catalog else { return [:] }

        var sampleUpdateIDs: [Int: Int] = [:]
        for circle in circles {
            guard let blockID = circle.blockId,
                  let updateID = circle.updateId,
                  (circle.spaceNo ?? 0) > 0,
                  sampleUpdateIDs[blockID] == nil
            else { continue }
            sampleUpdateIDs[blockID] = updateID
        }
        guard !sampleUpdateIDs.isEmpty,
              let locations = try? await catalog.bookmarkLocations(
                  updateIDs: Array(sampleUpdateIDs.values)
              )
        else { return [:] }

        var hallNamesByMapID: [Int: String] = [:]
        for day in dataSource.comiket.days {
            for hall in day.halls where hallNamesByMapID[hall.externalMapId] == nil {
                hallNamesByMapID[hall.externalMapId] = hall.name
            }
        }

        var result: [Int: String] = [:]
        for location in locations {
            // Prefer the exact hall ("東1") from the layout over the map
            // group ("東123") that spans several halls.
            guard let hallName = location.hallName?.nilIfBlank
                ?? hallNamesByMapID[location.mapID]
            else { continue }
            result[location.tableID.blockID] = hallName
        }
        return result
    }

    nonisolated private static func buildFixtureCirclesAndSearchDocuments(
        _ fixtureCircles: [ExploreCircle]
    ) async -> ([ExploreCircle], [ExploreSearchDocument])? {
        let sortedCircles = sorted(fixtureCircles.map { circle in
            var circle = circle
            circle.tags = canonicalTagLabels(
                circle.tags + (circle.enrichment?.tagLabels ?? [])
            )
            return circle
        })
        return await buildSearchDocuments(for: sortedCircles).map { (sortedCircles, $0) }
    }

    nonisolated private static func isOnMainThread() -> Bool {
        Thread.isMainThread
    }

    nonisolated private static func buildCirclesAndSearchDocuments(
        trace: Workflow,
        circles: [CirclemsDataSchema.ComiketCircleWC],
        extensions: [CirclemsDataSchema.ComiketCircleExtend],
        genresByID: [Int: String],
        blocksByID: [Int: String],
        enrichments: [Int: CatalogCircleEnrichment],
        hallNamesByBlockID: [Int: String]
    ) async -> ([ExploreCircle], [ExploreSearchDocument])? {
        defer { trace.finish(.cancelled) }
        trace.phase("index.pair")
        trace.set(.main, isOnMainThread() ? 1 : 0)
        let extensionsByCircleID = Dictionary(uniqueKeysWithValues: extensions.map { ($0.id, $0) })
        let pairedCircles = CatalogCirclePairing.groups(
            circles: circles,
            extensionsByCircleID: extensionsByCircleID
        )
        var builtCircles: [ExploreCircle] = []
        builtCircles.reserveCapacity(pairedCircles.count)
        for (index, memberCircles) in pairedCircles.enumerated() {
            if index.isMultiple(of: 256), Task.isCancelled { return nil }
            guard let circle = memberCircles.first else { continue }
            let enrichment = ExploreCircle.enrichment(of: memberCircles, in: enrichments)
            var seenHandles: Set<String> = []
            let xHandles = memberCircles.flatMap { member -> [String] in
                [
                    CircleExternalLinkNormalizer.searchableXHandle(
                        from: extensionsByCircleID[member.id]?.twitterURL,
                        allowsBareHandle: true
                    ),
                    CircleExternalLinkNormalizer.searchableXHandle(
                        from: member.url,
                        allowsBareHandle: false
                    ),
                ].compactMap { $0 }
            }.filter { seenHandles.insert($0.lowercased()).inserted }
            builtCircles.append(
                ExploreCircle(
                    circle: circle,
                    memberCircles: memberCircles,
                    genreName: circle.genreId.flatMap { genresByID[$0] },
                    blockName: circle.blockId.flatMap { blocksByID[$0] } ?? "",
                    tags: enrichment?.tagLabels ?? [],
                    enrichment: enrichment,
                    hallName: circle.blockId.flatMap { hallNamesByBlockID[$0] },
                    xHandles: xHandles
                )
            )
        }
        guard !Task.isCancelled else { return nil }
        trace.phase("index.sort")
        let sortedCircles = sorted(builtCircles)
        trace.phase("index.documents")
        guard let docs = await buildSearchDocuments(for: sortedCircles) else { return nil }
        trace.finish(.ready, [.documents: docs.count])
        return (sortedCircles, docs)
    }

    nonisolated private static func buildSearchDocuments(
        for circles: [ExploreCircle]
    ) async -> [ExploreSearchDocument]? {
        guard !Task.isCancelled else { return nil }
        if circles.count < 2_048 {
            var documents: [ExploreSearchDocument] = []
            documents.reserveCapacity(circles.count)
            for (index, circle) in circles.enumerated() {
                if index.isMultiple(of: 256), Task.isCancelled { return nil }
                documents.append(ExploreSearchDocument(circle: circle))
            }
            return documents
        }

        let workerCount = min(max(ProcessInfo.processInfo.activeProcessorCount, 2), 6)
        let chunkSize = (circles.count + workerCount - 1) / workerCount
        let chunkCount = (circles.count + chunkSize - 1) / chunkSize
        let orderedChunks = await withTaskGroup(of: (Int, [ExploreSearchDocument])?.self) { group -> [[ExploreSearchDocument]?]? in
            for chunkIndex in 0..<chunkCount {
                let start = chunkIndex * chunkSize
                let end = min(start + chunkSize, circles.count)
                let slice = circles[start..<end]
                group.addTask {
                    var sliceDocs: [ExploreSearchDocument] = []
                    sliceDocs.reserveCapacity(end - start)
                    for (offset, circle) in slice.enumerated() {
                        if offset.isMultiple(of: 256), Task.isCancelled { return nil }
                        sliceDocs.append(ExploreSearchDocument(circle: circle))
                    }
                    return (chunkIndex, sliceDocs)
                }
            }
            var chunks = [[ExploreSearchDocument]?](repeating: nil, count: chunkCount)
            for await result in group {
                guard let (chunkIndex, sliceDocs) = result, !Task.isCancelled else {
                    group.cancelAll()
                    return nil
                }
                chunks[chunkIndex] = sliceDocs
            }
            return chunks
        }
        guard let orderedChunks, !Task.isCancelled else { return nil }
        var documents: [ExploreSearchDocument] = []
        documents.reserveCapacity(circles.count)
        for chunk in orderedChunks {
            guard let chunk else { return nil }
            documents.append(contentsOf: chunk)
        }
        return documents
    }

    nonisolated private static func sorted(_ circles: [ExploreCircle]) -> [ExploreCircle] {
        circles.sorted(by: catalogOrder)
    }

    nonisolated static func canonicalTagLabels(_ rawTags: [String]) -> [String] {
        var seen: Set<String> = []
        return rawTags.compactMap { rawValue in
            let tag = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !tag.isEmpty else { return nil }
            let key = tag
                .precomposedStringWithCompatibilityMapping
                .folding(
                    options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                    locale: Locale(identifier: "en_US_POSIX")
                )
                .split(whereSeparator: \.isWhitespace)
                .joined(separator: " ")
            return seen.insert(key).inserted ? tag : nil
        }
    }

    nonisolated private static func catalogOrder(
        _ lhs: ExploreCircle,
        _ rhs: ExploreCircle
    ) -> Bool {
        let lhsKey = (
            lhs.circle.blockId ?? .max,
            lhs.circle.spaceNo ?? .max,
            lhs.circle.spaceNoSub ?? .max
        )
        let rhsKey = (
            rhs.circle.blockId ?? .max,
            rhs.circle.spaceNo ?? .max,
            rhs.circle.spaceNoSub ?? .max
        )
        if lhsKey.0 != rhsKey.0 { return lhsKey.0 < rhsKey.0 }
        if lhsKey.1 != rhsKey.1 { return lhsKey.1 < rhsKey.1 }
        return lhsKey.2 < rhsKey.2
    }
}

private extension String {
    var nilIfBlank: String? {
        trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : self
    }
}
