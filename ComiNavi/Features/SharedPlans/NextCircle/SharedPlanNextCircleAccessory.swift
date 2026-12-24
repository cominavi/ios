import SwiftUI

/// Where the next-circle accessory is attached (design §5.5): the tab's
/// current plan on one of its event days. Decided when the scene becomes
/// active and at midnight, and kept for the day, so it never comes and goes
/// while you use the app.
struct SharedPlanNextCircleAttachment: Equatable {
    let planID: String
    let day: Int

    @MainActor
    static func decide(
        store: SharedPlanStore,
        comiket: Comiket?,
        userID: String?,
        now: Date = EventClock.now
    ) -> SharedPlanNextCircleAttachment? {
        guard let comiket,
              let userID,
              let day = SharedPlanEventDaySyncHold.eventDay(comiket.days, at: now),
              let planID = SharedPlanPrimaryMapCircleProvider.primaryPlanID(
                  store: store,
                  userID: userID,
                  eventNumber: comiket.number
              ),
              let plan = store.plans.first(where: { $0.id == planID }),
              plan.role != .viewer
        else { return nil }
        return SharedPlanNextCircleAttachment(planID: planID, day: day)
    }

    /// The next midnight in the venue's time zone.
    static func nextMidnight(after now: Date = EventClock.now) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = EventClock.venueTimeZone
        let start = calendar.startOfDay(for: now)
        return calendar.date(byAdding: .day, value: 1, to: start) ?? now.addingTimeInterval(86_400)
    }
}

/// The accessory under every tab on iOS 26.1 and later. Earlier systems
/// show the same bar at the bottom of the Plan screen instead.
struct SharedPlanNextCircleAccessory: ViewModifier {
    let store: SharedPlanStore
    let comiket: Comiket?
    let userID: String?
    var router: SharedPlanRouter = AppData.sharedPlanRouter
    var state: SharedPlanNextCircleState = AppData.sharedPlanNextCircle

    @Environment(\.scenePhase) private var scenePhase
    @State private var attachment: SharedPlanNextCircleAttachment?

    func body(content: Content) -> some View {
        Group {
            if #available(iOS 26.1, *) {
                content.tabViewBottomAccessory(isEnabled: attachment != nil) {
                    if let attachment {
                        SharedPlanNextCircleAccessoryContent(
                            model: model(attachment.planID),
                            day: attachment.day,
                            state: state
                        ) { pick in
                            open(pick, planID: attachment.planID)
                        }
                        .task(id: attachment) {
                            await model(attachment.planID).load()
                        }
                    }
                }
            } else {
                content
            }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active { decide() }
        }
        // Until the plans and the catalog arrive there is nothing to
        // decide; the first answer counts as the launch's.
        .onChange(of: store.isLoaded) { decide(onlyWhenUnset: true) }
        .onChange(of: store.plans.map(\.id)) { decide(onlyWhenUnset: true) }
        .onChange(of: comiket?.number) { decide(onlyWhenUnset: true) }
        .onChange(of: userID) { decide() }
        .task(id: userID) {
            // The Map may be the first tab; the plans are needed to decide.
            if userID != nil, !store.isLoaded { await store.load() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .sharedPlanPrimaryPlanDidChange)) { _ in
            decide()
        }
        .task(id: attachment) {
            let midnight = SharedPlanNextCircleAttachment.nextMidnight()
            try? await Task.sleep(for: .seconds(max(1, midnight.timeIntervalSince(EventClock.now))))
            guard !Task.isCancelled else { return }
            decide()
        }
    }

    private func decide(onlyWhenUnset: Bool = false) {
        guard !onlyWhenUnset || attachment == nil else { return }
        attachment = SharedPlanNextCircleAttachment.decide(store: store, comiket: comiket, userID: userID)
    }

    private func model(_ planID: String) -> SharedPlanPlanModel {
        SharedPlanModelCache.shared.model(
            planID: planID,
            store: store,
            me: userID
        )
    }

    private func open(_ pick: SharedPlanNextCircle, planID: String) {
        switch pick {
        case let .circle(wcID, _, _):
            router.open(.circle(planID: planID, wcID: wcID))
        case .nothingLeft:
            router.open(.toBuy(planID: planID))
        }
    }
}

/// The same bar at the bottom of the Plan screen where the system has no
/// tab bar accessory (before iOS 26.1). Not in landscape on iPhone, where
/// the height is needed for the list (§5.21).
struct SharedPlanNextCircleInset: ViewModifier {
    let model: SharedPlanPlanModel
    var router: SharedPlanRouter = AppData.sharedPlanRouter
    var state: SharedPlanNextCircleState = AppData.sharedPlanNextCircle

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var attachment: SharedPlanNextCircleAttachment?

    func body(content: Content) -> some View {
        if #available(iOS 26.1, *) {
            content
        } else {
            content
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if let attachment, attachment.planID == model.planID, verticalSizeClass != .compact {
                        SharedPlanNextCircleBar(model: model, day: attachment.day, state: state) { pick in
                            switch pick {
                            case let .circle(wcID, _, _):
                                router.open(.circle(planID: model.planID, wcID: wcID))
                            case .nothingLeft:
                                model.requestedLens = .toBuy
                            }
                        }
                        .padding(.vertical, 6)
                        .background(.bar)
                        .overlay(alignment: .top) { Divider() }
                    }
                }
                .onChange(of: scenePhase, initial: true) { _, phase in
                    if phase == .active { decide() }
                }
                .onChange(of: model.store.isLoaded) { if attachment == nil { decide() } }
                .onReceive(NotificationCenter.default.publisher(for: .sharedPlanPrimaryPlanDidChange)) { _ in
                    decide()
                }
                // The catalog can open after the plan is on screen.
                .onChange(of: model.catalogDataSource?.loadedComiketNumber) {
                    if attachment == nil { decide() }
                }
                .task(id: attachment) {
                    let midnight = SharedPlanNextCircleAttachment.nextMidnight()
                    try? await Task.sleep(for: .seconds(max(1, midnight.timeIntervalSince(EventClock.now))))
                    guard !Task.isCancelled else { return }
                    decide()
                }
        }
    }

    private func decide() {
        attachment = SharedPlanNextCircleAttachment.decide(
            store: model.store,
            comiket: model.catalogDataSource?.comiket,
            userID: model.me
        )
    }
}
