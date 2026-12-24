#if DEBUG
import Foundation
import os
import UIKit

/// A Debug-only world for agents and screenshots. `-cominavi-scenario <name>`
/// signs the real app in as Mika against in-process fakes of the ComiNavi
/// service, so the real screens, stores and Automerge documents run offline
/// with the same data on every launch. See docs/agent-debugging.md.
///
/// A scenario implies `-cominavi-demo-data` and a hidden debugger. It moves
/// the app to the fail-closed origin `https://scenario.cominavi.test` with a
/// storage namespace of its own, and `CominaviServiceClient.shared` refuses
/// every request, so nothing a scenario does can reach production.
final class AppScenario: Sendable {
    enum Name: String, CaseIterable, Sendable {
        /// No ComiNavi account: what someone sees before signing in.
        case signedOut = "signed-out"
        /// Mika with an avatar and no plans.
        case signedIn = "signed-in"
        /// Mika and five friends, three plans, notifications, a stored X import
        /// and eight favorites.
        case team
        /// `team` with friends editing every few seconds.
        case teamLive = "team-live"
        /// `team` plus a pending invitation to a fourth plan.
        case invite
        /// `signed-in` plus a working Import from X.
        case xImport = "x-import"
        /// Mika's group for the summer event: six friends, Day 1 and Day 2,
        /// every item status and decision (docs/design/shared-plans-v2.md §9.9).
        case summerRun = "summer-run"
        /// `summer-run` on a device that has never connected to the plan, so
        /// it holds no offline edit permission and editing is disabled.
        case summerRunNoLease = "summer-run-no-lease"
        /// `summer-run` where the server refuses this device's first sync
        /// frame as an invalid change, so the plan holds unsent changes
        /// until Try Again.
        case summerRunUnsent = "summer-run-unsent"

        var hasTeam: Bool { [.team, .teamLive, .invite].contains(self) }
        var hasFriends: Bool { ScenarioSeed.peerPlan(for: self) != nil }
        /// The sync socket never opens, as for a device offline since joining.
        var refusesSync: Bool { self == .summerRunNoLease }
        /// The first sync frame is refused with `invalid_plan_operation`.
        var rejectsFirstSyncFrame: Bool { self == .summerRunUnsent }
        var hasPendingInvitation: Bool { self == .invite }
        var seedsStoredXImport: Bool { hasTeam }
        var defaultPeerMode: PeerMode { self == .teamLive ? .live : .off }
        var isSignedIn: Bool { self != .signedOut }
    }

    /// How the fake friends edit plan A after launch.
    enum PeerMode: String, CaseIterable, Sendable {
        /// Nothing changes after launch.
        case off
        /// One scripted edit every few seconds.
        case live
        /// One scripted edit per `net.cominavi.scenario.step` Darwin notification.
        case step
    }

    static let launchArgument = "-cominavi-scenario"
    static let peersLaunchArgument = "-cominavi-scenario-peers"
    /// `-cominavi-scenario-profile offline`: name and photo changes fail as
    /// if the iPhone were offline, so they wait in the outbox.
    static let profileLaunchArgument = "-cominavi-scenario-profile"
    /// `-cominavi-scenario-circlems refused|sign-in|offline`: copying to
    /// Circle.ms fails, so each state of the Circle.ms page can be seen.
    static let circlemsLaunchArgument = "-cominavi-scenario-circlems"

    /// How the scenario's copies to Circle.ms answer.
    enum CirclemsMode: String, Equatable {
        /// Copies succeed: 3 added, 1 updated.
        case copies
        /// `refused`: as the service answers when Circle.ms refuses the
        /// connection it keeps (`provider_credential_unavailable`).
        case refused
        /// `sign-in`: Circle.ms asks the person to sign in again.
        case signIn = "sign-in"
        /// `offline`: the request never reaches the service.
        case offline
    }
    /// `-cominavi-scenario-plans slow`: every Shared Plans request takes
    /// 3 s, so loading states stay on screen long enough to see.
    /// `-cominavi-scenario-plans offline`: every Shared Plans request fails
    /// as if the iPhone were offline, so screens show what they say when
    /// the plan list can't be fetched.
    /// `-cominavi-scenario-plans left-day-2`: the plan list no longer has
    /// Day 2 Sweets, as after its owner removed Mika. The Inbox still has
    /// its rows.
    static let plansLaunchArgument = "-cominavi-scenario-plans"
    static let slowPlansLatency = Duration.seconds(3)
    /// `-cominavi-scenario-join full|removed|stopped|offline`: the sheet
    /// shows the plan, and Join is refused with that reason or never
    /// reaches the service (`ScenarioJoinAnswer`).
    static let joinLaunchArgument = "-cominavi-scenario-join"
    /// `-cominavi-scenario-catalog opening|downloading|failed|failed-download`: the catalog
    /// tabs stay on that loading or failure surface (`ScenarioCatalogHold`).
    /// `late` opens the demo catalog a few seconds after the first screen.
    static let catalogLaunchArgument = "-cominavi-scenario-catalog"
    static let serviceOrigin = URL(string: "https://scenario.cominavi.test")!
    static let stepNotificationName = "net.cominavi.scenario.step"
    static let log = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "llc.mikunet.cominavi",
        category: "scenario"
    )

    /// The scenario of this launch, parsed once from the process arguments.
    /// It must not read `AppEnvironment` or `AppData`, which read it.
    static let current: AppScenario? = parse(arguments: ProcessInfo.processInfo.arguments)

    let name: Name
    let peerMode: PeerMode
    /// The catalog state the Map and Explore tabs stay on, if any.
    let catalogHold: ScenarioCatalogHold?
    let avatars: ScenarioAvatarStore
    let profileService: ScenarioProfileService
    let accountService: ScenarioAccountService
    let sharedPlanServer: ScenarioSharedPlanServer
    let followingImport: ScenarioFollowingImportService
    let peers: ScenarioPeerDirector

    init(
        name: Name,
        peerMode: PeerMode? = nil,
        profileOffline: Bool = false,
        circlemsMode: CirclemsMode = .copies,
        plansSlow: Bool = false,
        catalogHold: ScenarioCatalogHold? = nil,
        plansOffline: Bool = false,
        joinAnswer: ScenarioJoinAnswer = .accepts,
        leftPlanIDs: Set<String> = [],
        now: Date = Date()
    ) {
        self.name = name
        self.peerMode = peerMode ?? name.defaultPeerMode
        self.catalogHold = catalogHold
        avatars = ScenarioAvatarStore(members: ScenarioCast.all + ScenarioCast.former)
        profileService = ScenarioProfileService(
            avatars: avatars,
            linksEveryProvider: name.hasTeam,
            isSignedIn: name.isSignedIn,
            isOffline: profileOffline
        )
        accountService = ScenarioAccountService(profileService: profileService, circlemsMode: circlemsMode)
        sharedPlanServer = ScenarioSharedPlanServer(
            scenario: name,
            now: now,
            restLatency: plansSlow ? Self.slowPlansLatency : ScenarioSharedPlanServer.defaultRESTLatency,
            isOffline: plansOffline,
            joinAnswer: joinAnswer,
            leftPlanIDs: leftPlanIDs
        )
        followingImport = ScenarioFollowingImportService()
        peers = ScenarioPeerDirector(
            server: sharedPlanServer,
            script: ScenarioSeed.peerPlan(for: name)?.script ?? []
        )
    }

    /// The storage-namespace component that keeps each scenario's Keychain
    /// items, defaults and files apart from real data and from each other.
    var storageComponent: String { "scenario-\(name.rawValue)" }

    static func parse(arguments: [String]) -> AppScenario? {
        guard let index = arguments.lastIndex(of: launchArgument) else { return nil }
        let rawName = arguments.indices.contains(index + 1) ? arguments[index + 1] : ""
        guard let name = Name(rawValue: rawName) else {
            // A typo must not silently launch the real, signed-out app.
            fatalError(
                "Unknown scenario '\(rawName)'. Use one of: "
                    + Name.allCases.map(\.rawValue).joined(separator: ", ")
            )
        }
        var peerMode: PeerMode?
        if let peersIndex = arguments.lastIndex(of: peersLaunchArgument) {
            let rawMode = arguments.indices.contains(peersIndex + 1) ? arguments[peersIndex + 1] : ""
            guard let mode = PeerMode(rawValue: rawMode) else {
                fatalError(
                    "Unknown scenario peer mode '\(rawMode)'. Use one of: "
                        + PeerMode.allCases.map(\.rawValue).joined(separator: ", ")
                )
            }
            peerMode = mode
        }
        var profileOffline = false
        if let profileIndex = arguments.lastIndex(of: profileLaunchArgument) {
            let rawMode = arguments.indices.contains(profileIndex + 1) ? arguments[profileIndex + 1] : ""
            guard rawMode == "offline" else {
                fatalError("Unknown scenario profile mode '\(rawMode)'. Use offline.")
            }
            profileOffline = true
        }
        var circlemsMode = CirclemsMode.copies
        if let circlemsIndex = arguments.lastIndex(of: circlemsLaunchArgument) {
            let rawMode = arguments.indices.contains(circlemsIndex + 1) ? arguments[circlemsIndex + 1] : ""
            guard let mode = CirclemsMode(rawValue: rawMode), mode != .copies else {
                fatalError("Unknown scenario Circle.ms mode '\(rawMode)'. Use refused, sign-in or offline.")
            }
            circlemsMode = mode
        }
        var plansSlow = false
        var plansOffline = false
        var leftPlanIDs: Set<String> = []
        if let plansIndex = arguments.lastIndex(of: plansLaunchArgument) {
            let rawMode = arguments.indices.contains(plansIndex + 1) ? arguments[plansIndex + 1] : ""
            switch rawMode {
            case "slow": plansSlow = true
            case "offline": plansOffline = true
            case "left-day-2": leftPlanIDs = [ScenarioSeed.planB.id]
            default: fatalError("Unknown scenario plans mode '\(rawMode)'. Use slow, offline or left-day-2.")
            }
        }
        var joinAnswer = ScenarioJoinAnswer.accepts
        if let joinIndex = arguments.lastIndex(of: joinLaunchArgument) {
            let rawMode = arguments.indices.contains(joinIndex + 1) ? arguments[joinIndex + 1] : ""
            guard let answer = ScenarioJoinAnswer(rawValue: rawMode), answer != .accepts else {
                fatalError("Unknown scenario join answer '\(rawMode)'. Use full, removed, stopped or offline.")
            }
            joinAnswer = answer
        }
        var catalogHold: ScenarioCatalogHold?
        if let catalogIndex = arguments.lastIndex(of: catalogLaunchArgument) {
            let rawMode = arguments.indices.contains(catalogIndex + 1) ? arguments[catalogIndex + 1] : ""
            guard let hold = ScenarioCatalogHold(rawValue: rawMode) else {
                fatalError(
                    "Unknown scenario catalog hold '\(rawMode)'. Use one of: "
                        + ScenarioCatalogHold.allCases.map(\.rawValue).joined(separator: ", ")
                )
            }
            catalogHold = hold
        }
        return AppScenario(
            name: name,
            peerMode: peerMode,
            profileOffline: profileOffline,
            circlemsMode: circlemsMode,
            plansSlow: plansSlow,
            catalogHold: catalogHold,
            plansOffline: plansOffline,
            joinAnswer: joinAnswer,
            leftPlanIDs: leftPlanIDs
        )
    }

    /// Runs once from `application(_:didFinishLaunchingWithOptions:)`, before
    /// the first view loads the profile or the catalog.
    @MainActor
    func install() {
        Self.log.notice(
            "Scenario \(self.name.rawValue, privacy: .public) (peers \(self.peerMode.rawValue, privacy: .public)) at \(Self.serviceOrigin.absoluteString, privacy: .public)"
        )
        // Each launch starts from the seed: drop favorites, imports and
        // plan caches that an earlier launch of this scenario wrote.
        try? DirectoryManager.shared.removeApplicationSupportData(
            publicUserID: ScenarioCast.mika.userID
        )
        SharedPlanLensStorage.removeAll()
        AccountDefaults.removeAll(publicUserID: ScenarioCast.mika.userID)
        avatars.renderAll()
        profileService.prepare {
            // Avatar views read the shared image cache before the loader, so
            // an image cached by an earlier launch must not answer for a
            // revision that now has different bytes.
            await RemoteImagePipeline.clear(.profileImages)
        }

        let inbox = AppData.sharedPlanInvitationInbox
        inbox.clear()
        if name.hasPendingInvitation,
           let url = SharedPlanInvitationLink.fallbackURL(token: ScenarioSeed.inviteToken)
        {
            inbox.receive(url: url)
        }

        if name.seedsStoredXImport {
            Task { @MainActor in
                await Self.seedStoredXImport()
                await Self.seedFavorites()
            }
        }
        if name.hasFriends {
            Task { await peers.start(mode: peerMode) }
        }
    }

    /// Writes an earlier Import from X result once the demo catalog is open,
    /// so the import page shows results without a network call.
    @MainActor
    private static func seedStoredXImport() async {
        let library = AppData.catalogLibrary
        let deadline = Date().addingTimeInterval(300)
        while library.dataSource == nil, Date() < deadline {
            try? await Task.sleep(for: .milliseconds(250))
        }
        guard let dataSource = library.dataSource else { return }
        do {
            try await dataSource.waitUntilReady()
            let seed = ScenarioFollowingImportService.storedResult(
                eventNumber: dataSource.comiket.number,
                importedAt: Date().addingTimeInterval(-26 * 60 * 60)
            )
            try await dataSource.userPlanStore.mergeFollowingImport(
                state: seed.state,
                sources: seed.sources
            )
            // Profile may have read the results before they were written.
            if let search = XCircleSearch.existing(eventNumber: dataSource.comiket.number),
               !search.isSearching
            {
                await search.load()
            }
        } catch {
            log.error("Seeding the X import failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Mika's favorites on the map: one already in plan A and seven that are
    /// not, across both days, so Add to Plan has favorites to offer.
    @MainActor
    private static func seedFavorites() async {
        guard let dataSource = AppData.catalogLibrary.dataSource else { return }
        let favorites: [(wcID: Int, color: BookmarkColor)] = [
            (ScenarioSeed.gloomySunday, .orange),
            (ScenarioSeed.irukaGoya, .orange),
            (ScenarioSeed.kakiNoTane, .orange),
            (ScenarioSeed.remnants, .blue),
            (ScenarioSeed.ichigoUraraka, .orange),
            (ScenarioSeed.yamadaIchizoku, .blue),
            (ScenarioSeed.kinokoNomi, .orange),
            (ScenarioSeed.essentia, .green),
        ]
        let colors = Dictionary(favorites.map { ($0.wcID, $0.color) }, uniquingKeysWith: { first, _ in first })
        do {
            try await dataSource.waitUntilReady()
            let locations = try await dataSource.mapCatalog.bookmarkLocations(
                publicCircleIDs: favorites.map(\.wcID)
            )
            let bookmarks = locations.compactMap { location -> MapBookmark? in
                guard let color = colors[location.publicCircleID] else { return nil }
                return MapBookmark(
                    eventNumber: dataSource.comiket.number,
                    publicCircleID: location.publicCircleID,
                    catalogCircleID: location.catalogCircleID,
                    updateID: location.updateID,
                    day: location.day,
                    mapID: location.mapID,
                    tableID: location.tableID,
                    subspace: location.subspace,
                    color: color,
                    memo: "",
                    modifiedAt: ScenarioSeed.authoredBase,
                    syncState: .synced
                )
            }
            try await dataSource.userPlanStore.upsert(bookmarks)
        } catch {
            log.error("Seeding favorites failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Fail-closed service client

    /// The client that `CominaviServiceClient.shared` becomes under a
    /// scenario: no Keychain session, and a transport that refuses every
    /// request instead of sending it. Every screen in scope uses a fake; any
    /// other call fails here and is logged.
    static func failClosedServiceClient() -> CominaviServiceClient? {
        guard current != nil else { return nil }
        return CominaviServiceClient(
            baseURL: serviceOrigin,
            transport: { request in
                log.notice("Refused \(request.httpMethod ?? "GET", privacy: .public) \(request.url?.absoluteString ?? "", privacy: .public)")
                throw URLError(.notConnectedToInternet)
            },
            streamingTransport: { request in
                log.notice("Refused stream \(request.url?.absoluteString ?? "", privacy: .public)")
                throw URLError(.notConnectedToInternet)
            },
            sessionStore: EphemeralCominaviAuthenticationSessionStore()
        )
    }

    /// The Shared Plan store of a scenario: the fake server is the only
    /// source of truth, and nothing is persisted between launches.
    @MainActor
    func makeSharedPlanStore(
        actorUserID: @escaping @MainActor @Sendable () -> String?
    ) -> SharedPlanStore {
        SharedPlanStore(
            persistence: InMemorySharedPlanPersistence(),
            remote: sharedPlanServer,
            syncRequestAuthorizer: sharedPlanServer,
            syncConnector: sharedPlanServer,
            actorUserID: actorUserID
        )
    }
}
#endif
