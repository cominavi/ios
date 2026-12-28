import Kingfisher
import SwiftUI
import UIKit

struct CircleDetailView: View {
    let circles: [CirclemsDataSchema.ComiketCircleWC]
    let dataSource: CirclemsDataSource
    let tags: [String]
    let favoriteColorLabelStore: FavoriteColorLabelStore
    /// False for "Circle Page" opened from a plan's Circle screen, which
    /// hides the plan control and the "In Summer run" sections so there is
    /// no route back into the plan from inside it (design §5.10).
    let showsSharedPlans: Bool

    @State private var details: CatalogCircleDetails?
    /// The items read from the item list posts' pictures, by post.
    @State private var itemLists: [String: ShinagakiItemList] = [:]
    @State private var extensionsByCircleID: [Int: CirclemsDataSchema.ComiketCircleExtend] = [:]
    @State private var circleAddress: ComiketSpaceAddress?
    @State private var circleHallMapName: String?
    @State private var isOpeningMap = false
    @State private var planModel: CircleUserPlanModel
    @State private var sharedPlans: SharedPlanCircleDetailModel?
    /// The bar and the sheets.
    @State private var screenModel: CircleDetailScreenModel

    init(
        circle: CirclemsDataSchema.ComiketCircleWC,
        dataSource: CirclemsDataSource,
        tags: [String] = [],
        favoriteColorLabelStore: FavoriteColorLabelStore =
            AppData.favoriteColorLabelStore,
        showsSharedPlans: Bool = true
    ) {
        circles = [circle]
        self.dataSource = dataSource
        self.tags = tags
        self.favoriteColorLabelStore = favoriteColorLabelStore
        self.showsSharedPlans = showsSharedPlans
        _planModel = State(initialValue: CircleUserPlanModel(
            circle: circle,
            dataSource: dataSource
        ))
        _screenModel = State(initialValue: CircleDetailScreenModel(title: Self.title(of: circle)))
    }

    init(
        circles: [CirclemsDataSchema.ComiketCircleWC],
        dataSource: CirclemsDataSource,
        tags: [String] = [],
        favoriteColorLabelStore: FavoriteColorLabelStore =
            AppData.favoriteColorLabelStore,
        showsSharedPlans: Bool = true
    ) {
        precondition(!circles.isEmpty)
        self.circles = circles.sorted { ($0.spaceNoSub ?? 0) < ($1.spaceNoSub ?? 0) }
        self.dataSource = dataSource
        self.tags = tags
        self.favoriteColorLabelStore = favoriteColorLabelStore
        self.showsSharedPlans = showsSharedPlans
        _planModel = State(initialValue: CircleUserPlanModel(
            circles: circles,
            dataSource: dataSource
        ))
        _screenModel = State(initialValue: CircleDetailScreenModel(title: Self.title(of: self.circles[0])))
    }

    private var circle: CirclemsDataSchema.ComiketCircleWC { circles[0] }
    private var isCombinedAB: Bool { circles.count == 2 }

    private static func title(of circle: CirclemsDataSchema.ComiketCircleWC) -> String {
        circle.circleName.nonBlank ?? String(localized: "Circle")
    }

    /// The page is `CircleDetailViewController` (cominavi/cominavi#102),
    /// with the bar, the sheets and the loads around it. The controller sets
    /// the screen's identifier itself.
    var body: some View {
        let screenModel = screenModel
        return pageBehavior(
            CircleDetailHostedPage(
                model: screenModel,
                dataSource: dataSource,
                header: headerContent,
                headerIslands: headerIslands(onSignIn: { screenModel.isShowingSignIn = true }),
                onOpenMap: openOnMap,
                sections: sectionsContent(
                    onShowDataSources: { screenModel.isShowingDataSources = true },
                    onOpenTag: { screenModel.openTag($0) },
                    onShowConfidence: { screenModel.confidencePost = $0 }
                )
            )
            .ignoresSafeArea()
            .modifier(
                CircleDetailNavigationTitle(
                    title: screenModel.title,
                    subtitle: screenModel.subtitle,
                    isVisible: screenModel.isHeaderScrolledAway
                )
            )
            .navigationBarTitleDisplayMode(.inline)
            // The hosted sections are outside this NavigationStack, so a tag
            // chip cannot push with a NavigationLink; it sets the model.
            .navigationDestination(item: Bindable(screenModel).openedTag) { tag in
                ExploreTagPage(
                    tag: tag,
                    day: circle.day ?? 1,
                    dataSource: dataSource,
                    favoriteColorLabelStore: favoriteColorLabelStore
                )
                .trackPage(.tag)
            }
            // From SwiftUI, so the sheet keeps the system's glass.
            .sheet(item: Bindable(screenModel).confidencePost) { post in
                ShinagakiConfidenceSheet(post: post)
                    .presentationDetents([.medium])
            },
            isShowingDataSources: Bindable(screenModel).isShowingDataSources,
            isShowingSignIn: Bindable(screenModel).isShowingSignIn
        )
        .trackPage(.circle, instance: circle.id)
        .onChange(of: navigationSubtitle, initial: true) { _, subtitle in
            screenModel.subtitle = subtitle
        }
    }

    /// The sections under the header in the UIKit page
    /// (`CircleDetailSectionsView`), in the order of `sections`.
    private func sectionsContent(
        onShowDataSources: @escaping () -> Void,
        onOpenTag: @escaping (String) -> Void,
        onShowConfidence: @escaping (CatalogShinagakiPost) -> Void
    ) -> CircleDetailSectionsContent {
        CircleDetailSectionsContent(
            sharedPlans: showsSharedPlans ? sharedPlans.map { AnyView(SharedPlanCircleDetailSections(model: $0)) } : nil,
            tags: combinedTags,
            onOpenTag: onOpenTag,
            userPlan: details?.extensionRecord?.WCId != nil && planModel.isFavorite
                ? (planModel, favoriteColorLabelStore)
                : nil,
            withdrawal: withdrawalClaims,
            attendancePost: details?.enrichment?.attendancePost,
            shinagaki: shinagakiPosts,
            itemLists: itemLists,
            itemPlan: itemLists.isEmpty ? nil : CircleItemPlan(availability: sharedPlanAvailability) { [screenModel] in
                screenModel.isShowingSignIn = true
            },
            onShowConfidence: onShowConfidence,
            about: hasAboutInformation
                ? CircleDetailAbout(
                    publication: circle.bookName.nonBlank,
                    description: circle.description.nonBlank,
                    memo: circle.memo.nonBlank
                )
                : nil,
            hasLoadedDetails: details != nil,
            onShowDataSources: onShowDataSources
        )
    }

    /// What the UIKit header shows (`CircleDetailHeaderView`).
    private var headerContent: CircleDetailHeaderContent {
        CircleDetailHeaderContent(
            circleID: circle.id,
            displayName: circle.circleName.nonBlank ?? String(localized: "Unnamed circle"),
            penName: circle.penName.nonBlank,
            favoriteColor: planModel.selectedColor,
            spaceLabel: spaceLabel,
            address: circleAddress,
            day: circle.day,
            dayDateText: dayDateText,
            hallGloss: hallGloss,
            canOpenMap: circle.updateId != nil,
            isOpeningMap: isOpeningMap
        )
    }

    /// The parts of the header that are still SwiftUI in the UIKit page.
    private func headerIslands(onSignIn: @escaping () -> Void) -> CircleDetailHeaderIslands {
        // Normalizing the links runs a data detector over every field, so
        // the islands compute them once per update.
        let links = externalLinks
        let otherLinks = links.filter { $0.kind != .xProfile }
        return CircleDetailHeaderIslands(
            xProfile: xProfile(from: links).map { profile in
                (profile, profile.displayName == circle.penName.nonBlank)
            },
            links: otherLinks,
            actions: CircleDetailActionsView.Content(
                isFavorite: planModel.isFavorite,
                isFavoriteUnavailable: isFavoriteUnavailable,
                plan: sharedPlanAvailability
            ),
            onToggleFavorite: { planModel.toggleFavorite() },
            onSignIn: onSignIn
        )
    }

    /// What the page does around its content whichever view draws it: the
    /// save error toast, the sheets, and the loads.
    private func pageBehavior(
        _ page: some View,
        isShowingDataSources: Binding<Bool>,
        isShowingSignIn: Binding<Bool>
    ) -> some View {
        page
            // Observed here rather than in the favorite settings section, which
            // only exists after a favorite succeeds, so a failed first toggle
            // still reports why the star reverted.
            .onChange(of: planModel.saveState) { _, state in
                guard case .failed(let message) = state else { return }
                AppToast.showError(
                    String(localized: "Could not save circle"),
                    subtitle: message
                )
                planModel.dismissSaveError()
            }
            .sheet(isPresented: isShowingDataSources) {
                CircleDetailDataSourcesSheet(
                    details: details,
                    officialCatalogLinks: officialCatalogLinks
                )
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: isShowingSignIn) {
                SignInSheet()
            }
            .onChange(of: AppData.profileStore.isIdentityVerified) { _, isVerified in
                if isVerified {
                    isShowingSignIn.wrappedValue = false
                }
            }
            .sharedPlanCircleDetail(showsSharedPlans ? sharedPlans : nil)
            .task(id: sharedPlansTaskID) {
                guard showsSharedPlans,
                      let key = sharedPlanCircleKey,
                      AppData.profileStore.isIdentityVerified,
                      let me = AppData.profileStore.profile?.id
                else {
                    sharedPlans = nil
                    return
                }
                let model = SharedPlanCircleDetailModel(
                    store: AppData.sharedPlanStore,
                    me: me,
                    key: key,
                    circleName: circle.circleName.nonBlank ?? "",
                    catalogDataSource: dataSource
                )
                sharedPlans = model
                await model.load()
            }
            .task(id: circle.id) {
                circleAddress = nil
                circleHallMapName = nil
                await loadCircleAddress()
            }
            .task(id: circle.id) {
                // Subscribe before the first read so a publication that commits
                // while details load still replaces any bundled fallback.
                let feedGenerations = await dataSource.storedFeedGenerations()
                await loadCircleDetails(includePlan: true)
                guard let feedGenerations else { return }
                for await _ in feedGenerations {
                    guard !Task.isCancelled else { return }
                    await loadCircleDetails(includePlan: false)
                }
            }
            .task(id: shinagakiPosts.map(\.id)) {
                for post in shinagakiPosts {
                    let list = await ShinagakiAnalysisStore.shared.currentList(
                        eventNumber: circle.comiketNo,
                        postID: post.id
                    )
                    guard !Task.isCancelled else { return }
                    if itemLists[post.id] != list { itemLists[post.id] = list }
                }
            }
    }

    /// Disables favorite controls only once details have loaded, so the
    /// star stays usable while the public circle ID is still resolving.
    private var isFavoriteUnavailable: Bool {
        details != nil && planModel.isFavoriteUnavailable && !planModel.isFavorite
    }

    private var sharedPlanAvailability: CircleDetailActionsView.PlanAvailability {
        guard showsSharedPlans else { return .hidden }
        guard AppData.profileStore.isIdentityVerified,
              AppData.profileStore.profile?.id != nil
        else { return .signedOut }
        return sharedPlans.map { .available($0) } ?? .unavailable
    }

    /// The circle and the account the Shared Plans controls belong to.
    private var sharedPlansTaskID: String {
        let account = AppData.profileStore.isIdentityVerified ? AppData.profileStore.profile?.id ?? "" : ""
        return "\(sharedPlanCircleKey?.id ?? ""):\(account)"
    }

    private var hasAboutInformation: Bool {
        circle.bookName.nonBlank != nil
            || circle.description.nonBlank != nil
            || circle.memo.nonBlank != nil
    }

    private var sharedPlanCircleKey: SharedPlanCircleKey? {
        guard let publicCircleID = details?.extensionRecord?.WCId else { return nil }
        return SharedPlanCircleKey(comiketNo: circle.comiketNo, wcID: publicCircleID)
    }

    private var shinagakiPosts: [CatalogShinagakiPost] {
        details?.enrichment?.posts ?? []
    }

    private var withdrawalClaims: [CatalogAttendanceClaim] {
        details?.enrichment?.withdrawalClaims ?? []
    }

    private var combinedTags: [String] {
        ExploreModel.canonicalTagLabels(
            details.map { $0.enrichment?.tagLabels ?? [] } ?? tags
        )
    }

    private var spaceLabel: String? {
        guard let blockID = circle.blockId,
              let block = dataSource.comiket.blocks.first(where: {
                  $0.externalBlockId == blockID
              }),
              let spaceNumber = circle.spaceNo
        else { return nil }

        let side = isCombinedAB ? "a+b" : (circle.spaceNoSub == 1 ? "b" : "a")
        return "\(block.name)\(String(format: "%02d", spaceNumber))\(side)"
    }

    /// The calendar date of the circle's day, such as "Sun, Aug 11", shown
    /// next to "Day 1" so attendees do not have to map day numbers to dates.
    private var dayDateText: String? {
        guard let dayIndex = circleAddress?.day ?? circle.day,
              let components = dataSource.comiket.days
                  .first(where: { $0.dayIndex == dayIndex })?.date
        else { return nil }

        var calendar = Calendar(identifier: .gregorian)
        if let timeZone = components.timeZone {
            calendar.timeZone = timeZone
        }
        guard let date = calendar.date(from: components) else { return nil }

        // The app's event-day format ("Sun, Aug 11"), without the year, so
        // the line matches the day pill and stays short.
        var style = Date.FormatStyle.dateTime.weekday(.abbreviated).month(.abbreviated).day()
        style.timeZone = calendar.timeZone
        return date.formatted(style)
    }

    /// An English gloss such as "West Halls 1–2" under the canonical Japanese
    /// hall text. Japanese readers already read the canonical text, so the
    /// gloss is omitted for them.
    private var hallGloss: String? {
        guard let circleHallMapName,
              Bundle.main.preferredLocalizations.first?.hasPrefix("ja") != true
        else { return nil }
        return CircleHallGloss.text(forMapName: circleHallMapName)
    }

    /// "Day 1 · West あ01a": the same space format as the header card,
    /// Explore, and map search.
    private var navigationSubtitle: String? {
        if let circleAddress {
            return String(localized: "Day \(circleAddress.day) · \(circleAddress.formatted(.short))")
        }
        if let day = circle.day, let spaceLabel {
            return String(localized: "Day \(day) · \(spaceLabel)")
        }
        if let day = circle.day {
            return String(localized: "Day \(day)")
        }
        return spaceLabel
    }

    private var externalLinks: [CircleExternalLink] {
        var seen: Set<String> = []
        var hasCirclemsLink = false
        return circles.flatMap { member in
            CircleExternalLinkNormalizer.links(
                circle: member,
                extensionRecord: extensionsByCircleID[member.id],
                enrichmentProfileURL: details?.enrichment?.primaryPost?.authorProfileURL
            )
        }.filter { link in
            // A combined space (a+b) is one circle with a Circle.ms page per
            // space: two chips that both say "Circle.ms" read as a mistake,
            // so the first space's page stands for both.
            if link.kind == .circlems {
                guard !hasCirclemsLink else { return false }
                hasCirclemsLink = true
            }
            return seen.insert(link.id).inserted
        }
    }

    private func xProfile(from links: [CircleExternalLink]) -> CircleXProfile? {
        guard let link = links.first(where: { $0.kind == .xProfile }) else {
            return nil
        }

        let post = details?.enrichment?.primaryPost
        let handle = post?.authorHandle
            ?? link.preview.trimmingCharacters(in: CharacterSet(charactersIn: "@"))
        let displayName = post?.authorName.nonBlank
            ?? circle.penName.nonBlank
            ?? circle.circleName.nonBlank
            ?? String(localized: "X profile")

        return CircleXProfile(
            url: link.url,
            displayName: displayName,
            handle: handle,
            avatarURL: post?.authorProfileImageURL
        )
    }

    private var officialCatalogLinks: [CircleExternalLink] {
        CircleExternalLinkNormalizer.links(from: [
            .init(circle.circlems, hint: .circlems),
            .init(extensionsByCircleID[circle.id]?.CirclemsPortalURL, hint: .circlems),
        ])
    }

    private func openOnMap() {
        guard !isOpeningMap,
              let updateID = circle.updateId
        else { return }

        isOpeningMap = true
        Task { @MainActor in
            defer { isOpeningMap = false }
            guard let locations = try? await dataSource.mapCatalog.bookmarkLocations(
                updateIDs: [updateID]
            ),
                let location = locations.first(where: {
                    $0.catalogCircleID == circle.id
                }),
                let sharedLocation = SharedComiketLocation(
                    eventNumber: dataSource.comiket.number,
                    sceneID: .init(day: location.day, mapID: location.mapID),
                    tableID: location.tableID,
                    subspace: location.subspace
                )
            else {
                AppToast.showError(
                    String(localized: "Couldn't find this space on the map"),
                    subtitle: nil
                )
                return
            }

            AppData.sharedLocationInbox.receive(url: sharedLocation.url)
        }
    }

    private func loadCircleDetails(includePlan: Bool) async {
        let trace = includePlan ? Workflow(.detail) : nil
        let loadedDetails = await withTaskGroup(
            of: (Int, CatalogCircleDetails).self,
            returning: [Int: CatalogCircleDetails].self
        ) { group in
            for member in circles {
                group.addTask { [dataSource] in
                    (member.id, await dataSource.getCircleDetails(circleID: member.id))
                }
            }
            var result: [Int: CatalogCircleDetails] = [:]
            for await (circleID, detail) in group { result[circleID] = detail }
            return result
        }
        guard !Task.isCancelled else { return }
        let primaryDetails = loadedDetails[circle.id]
        extensionsByCircleID = loadedDetails.compactMapValues(\.extensionRecord)
        let enrichments = loadedDetails.values.compactMap(\.enrichment)
        // Before the posts show, so a stored list is there from the
        // first frame and nothing moves.
        let loadedLists = await ShinagakiAnalysisStore.shared.storedLists(
            eventNumber: circle.comiketNo,
            postIDs: enrichments.flatMap(\.posts).map(\.id)
        )
        guard !Task.isCancelled else { return }
        itemLists = loadedLists
        details = CatalogCircleDetails(
            extensionRecord: primaryDetails?.extensionRecord,
            enrichment: enrichments.isEmpty
                ? nil
                : CatalogCircleEnrichment(
                    posts: uniquePosts(enrichments.flatMap(\.posts)),
                    attendanceClaims: enrichments.flatMap(\.attendanceClaims),
                    tags: enrichments.flatMap(\.tags)
                )
        )
        trace?.finish(.ready, [.menu: loadedLists.count, .count: enrichments.count])
        guard includePlan else { return }
        await planModel.load(publicCircleIDsByCatalogID: loadedDetails.reduce(into: [:]) {
            if let publicCircleID = $1.value.extensionRecord?.WCId {
                $0[$1.key] = publicCircleID
            }
        })
    }

    private func loadCircleAddress() async {
        let updateIDs = circles.compactMap(\.updateId)
        guard let locations = try? await dataSource.mapCatalog.bookmarkLocations(
            updateIDs: updateIDs
        ),
            let location = locations.first(where: { $0.catalogCircleID == circle.id }),
            let blockID = circle.blockId,
            let block = dataSource.comiket.blocks.first(where: { $0.externalBlockId == blockID }),
            // Without a hall the canonical address would be incomplete, so
            // the card keeps showing the plain space label instead.
            let hall = dataSource.comiket.days
                .first(where: { $0.dayIndex == location.day })?
                .halls.first(where: { $0.externalMapId == location.mapID })
        else { return }
        // The exact hall ("東2") gives "East Hall 2"; the map name ("E123")
        // covers several halls and is only the fallback.
        circleHallMapName = location.hallName.flatMap(CircleHallGloss.mapName(forHallName:))
            ?? hall.mapName
        circleAddress = ComiketSpaceAddress(
            day: location.day,
            hallName: location.resolvedHallName(in: dataSource.comiket) ?? hall.name,
            blockName: block.name,
            spaceNumber: location.tableID.spaceNumber,
            subspace: isCombinedAB ? nil : location.subspace,
            isCombinedAB: isCombinedAB
        )
    }

    private func uniquePosts(_ posts: [CatalogShinagakiPost]) -> [CatalogShinagakiPost] {
        var seen: Set<String> = []
        return posts.filter { seen.insert($0.id).inserted }
    }
}

struct CircleXProfile {
    let url: URL
    let displayName: String
    let handle: String
    let avatarURL: URL?
}

extension URL {
    var highResolutionXProfileImageURL: URL {
        guard host?.lowercased() == "pbs.twimg.com",
              path.contains("/profile_images/")
        else { return self }

        let thumbnailMarkers = ["_normal.", "_bigger.", "_mini."]
        guard let marker = thumbnailMarkers.first(where: path.contains) else {
            return self
        }

        var components = URLComponents(
            url: self,
            resolvingAgainstBaseURL: false
        )
        components?.path = path.replacingOccurrences(
            of: marker,
            with: "_400x400."
        )
        return components?.url ?? self
    }
}

private struct CircleDetailNavigationTitle: ViewModifier {
    let title: String
    let subtitle: String?
    let isVisible: Bool

    func body(content: Content) -> some View {
        // `navigationTitle` keeps the back menu and the VoiceOver screen
        // title; the principal item controls what the bar shows. Using the
        // principal item on every OS also avoids the extra subtitle row that
        // `navigationSubtitle` adds on iPad.
        content
            .navigationTitle(title)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    CircleDetailPrincipalTitle(
                        title: title,
                        subtitle: subtitle
                    )
                    .opacity(isVisible ? 1 : 0)
                    .accessibilityHidden(!isVisible)
                    .animation(.easeOut(duration: 0.15), value: isVisible)
                }
            }
    }
}

private struct CircleDetailPrincipalTitle: View {
    let title: String
    let subtitle: String?

    var body: some View {
        VStack(spacing: 0) {
            Text(title)
                .font(.headline)
                .lineLimit(1)

            // Bar chrome: one line each, truncated at the tail.
            if let subtitle {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct CircleDetailDataSourcesSheet: View {
    @Environment(\.dismiss) private var dismiss

    let details: CatalogCircleDetails?
    let officialCatalogLinks: [CircleExternalLink]

    var body: some View {
        NavigationStack {
            List {
                officialCatalogSection

                if !xEvidence.isEmpty {
                    publicXEvidenceSection
                }

            }
            .navigationTitle("Data sources")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    SheetCloseButton { dismiss() }
                        .accessibilityIdentifier("circle-data-sources-close")
                }
            }
        }
        .accessibilityIdentifier("circle-data-sources-sheet")
    }

    private var officialCatalogSection: some View {
        Section("Official catalog") {
            LabeledContent("Source") {
                Text("Circle.ms Web Catalog")
            }

            ForEach(officialCatalogLinks) { link in
                Link(destination: link.url) {
                    LucideLabel("Open on Circle.ms", icon: "arrow.up.right")
                }
                .accessibilityHint("Opens this circle in the Circle.ms Web Catalog")
            }

        }
    }

    private var publicXEvidenceSection: some View {
        Section("Public X evidence") {
            ForEach(xEvidence) { evidence in
                Link(destination: evidence.url) {
                    VStack(alignment: .leading, spacing: Spacing.xxSmall) {
                        Text(evidence.title)
                            .foregroundStyle(.primary)
                        Text(verbatim: "@\(evidence.authorHandle)")
                            .font(.meta)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .accessibilityHint("Opens the original public post")
            }
        }
    }

    private var xEvidence: [CatalogXEvidence] {
        let postEvidence = (details?.enrichment?.posts ?? []).map {
            CatalogXEvidence(
                id: "shinagaki:\($0.id)",
                title: "Item list post",
                url: $0.postURL,
                authorHandle: $0.authorHandle
            )
        }
        let attendanceEvidence = (details?.enrichment?.attendanceClaims ?? []).map {
            CatalogXEvidence(
                id: "attendance:\($0.id)",
                title: $0.status == .withdrawn ? "Withdrawal report" : "Attendance report",
                url: $0.postURL,
                authorHandle: $0.authorHandle
            )
        }

        var seenURLs: Set<URL> = []
        return (postEvidence + attendanceEvidence).filter {
            seenURLs.insert($0.url).inserted
        }
    }
}

private struct CatalogXEvidence: Identifiable {
    let id: String
    let title: LocalizedStringResource
    let url: URL
    let authorHandle: String
}

struct ShinagakiConfidenceSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let postConfidence: CatalogConfidence
    let placementConfidence: CatalogConfidence
    let overallConfidence: CatalogConfidence

    init(
        postConfidence: CatalogConfidence,
        placementConfidence: CatalogConfidence,
        overallConfidence: CatalogConfidence
    ) {
        self.postConfidence = postConfidence
        self.placementConfidence = placementConfidence
        self.overallConfidence = overallConfidence
    }

    init(post: CatalogShinagakiPost) {
        self.init(
            postConfidence: post.postConfidence,
            placementConfidence: post.placementConfidence,
            overallConfidence: post.overallConfidence
        )
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    confidenceRow(
                        title: "Post confidence",
                        confidence: postConfidence,
                        explanation: "How strongly the public X post appears to be an item list post."
                    )
                    confidenceRow(
                        title: "Placement confidence",
                        confidence: placementConfidence,
                        explanation: "How strongly the post is linked to this circle and its catalog space placement."
                    )
                    confidenceRow(
                        title: "Overall confidence",
                        confidence: overallConfidence,
                        explanation: "The lower of the two confidence levels above, so a weak post or placement match lowers the overall result."
                    )
                } footer: {
                    Text("These are automatic estimates from public information. Check the original post and space before relying on them.")
                }
            }
            .navigationTitle("Match confidence")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    SheetCloseButton { dismiss() }
                        .accessibilityIdentifier("shinagaki-confidence-close")
                }
            }
        }
        .accessibilityIdentifier("shinagaki-confidence-sheet")
    }

    /// The level beside the title, or under it at accessibility sizes,
    /// where "High confidence" on one line ran past the sheet's edge.
    private var confidenceTitleLayout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.xxSmall))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Spacing.medium))
    }

    private func confidenceRow(
        title: LocalizedStringResource,
        confidence: CatalogConfidence,
        explanation: LocalizedStringResource
    ) -> some View {
        HStack(alignment: .top, spacing: Spacing.medium) {
            Capsule()
                .fill(confidence.indicatorColor)
                .frame(width: 6, height: 28)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: Spacing.xSmall) {
                confidenceTitleLayout {
                    Text(title)
                        .font(.rowTitle)
                        .layoutPriority(1)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if dynamicTypeSize.isAccessibilitySize {
                        Text(confidence.title)
                            .font(.control)
                            .foregroundStyle(confidence.indicatorColor)
                    } else {
                        Text(confidence.title)
                            .font(.control)
                            .foregroundStyle(confidence.indicatorColor)
                            .singleLineToken()
                    }
                }

                Text(explanation)
                    .font(.rowSubtitle)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, Spacing.xSmall)
        .accessibilityElement(children: .combine)
    }
}

extension CatalogShinagakiPost {
    /// The lower of the post and placement confidences.
    var overallConfidence: CatalogConfidence {
        [postConfidence, placementConfidence].min { $0.indicatorRank < $1.indicatorRank } ?? .unmatched
    }
}

extension CatalogConfidence {
    var indicatorColor: Color {
        switch self {
        case .high:
            .green
        case .medium:
            .orange
        case .low:
            .red
        case .unmatched:
            .gray
        }
    }

    var indicatorRank: Int {
        switch self {
        case .high:
            3
        case .medium:
            2
        case .low:
            1
        case .unmatched:
            0
        }
    }
}

/// Builds an English gloss for a Big Sight hall from its catalog map name,
/// for example "W12" becomes "West Halls 1–2" and "E7" becomes "East Hall 7".
enum CircleHallGloss {
    /// The map-name form of an exact catalog hall: "東２" becomes "E2" and
    /// "西1" becomes "W1". Returns nil for names without a direction and number.
    static func mapName(forHallName hallName: String) -> String? {
        let compact = ComiketSpaceAddress.compactHallName(hallName)
        guard let first = compact.first,
              let direction = BigSightVenue.direction(matching: String(first))
        else { return nil }
        let digits = compact.dropFirst().compactMap(\.wholeNumberValue).map(String.init).joined()
        return digits.isEmpty ? nil : direction.mapNameLetter + digits
    }

    static func text(forMapName mapName: String) -> String? {
        guard let direction = mapName.uppercased().first else { return nil }
        let numbers = mapName.dropFirst().compactMap(\.wholeNumberValue)
        guard let first = numbers.first, let last = numbers.last else { return nil }

        let isSingleHall = first == last
        let range = isSingleHall ? "\(first)" : "\(first)–\(last)"
        switch (direction, isSingleHall) {
        case ("E", true): return String(localized: "East Hall \(range)")
        case ("E", false): return String(localized: "East Halls \(range)")
        case ("W", true): return String(localized: "West Hall \(range)")
        case ("W", false): return String(localized: "West Halls \(range)")
        case ("S", true): return String(localized: "South Hall \(range)")
        case ("S", false): return String(localized: "South Halls \(range)")
        default: return nil
        }
    }
}

extension Optional where Wrapped == String {
    var nonBlank: String? {
        guard let value = self?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty
        else { return nil }
        return value
    }
}
