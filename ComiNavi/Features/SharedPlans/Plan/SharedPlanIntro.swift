import SwiftUI

/// The tab root with no plans (design §5.1): what a plan is, a real item row
/// as the example, and one primary action.
struct SharedPlanIntro: View {
    let isSignedIn: Bool
    let createUnavailableReason: LocalizedStringResource?
    let onSignIn: (() -> Void)?
    let onCreate: () -> Void
    let onJoin: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Shop Comiket Together", tableName: "SharedPlans", comment: "Intro title")
                        .font(.system(.largeTitle, design: .rounded, weight: .bold))
                        .accessibilityAddTraits(.isHeader)
                    Text("Share one list with friends: who wants what, and who's buying it at each circle.", tableName: "SharedPlans", comment: "Intro body")
                        .font(.body)
                        .foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)

                SharedPlanItemRow(data: Self.sample)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)

                VStack(spacing: 12) {
                    if isSignedIn {
                        SharedPlanPrimaryButton(
                            title: String(localized: "New Plan", table: "SharedPlans", comment: "Intro primary button"),
                            systemImage: "plus",
                            isEnabled: createUnavailableReason == nil,
                            action: onCreate
                        )
                        .accessibilityIdentifier("shared-plan-create-button")
                        if let createUnavailableReason {
                            Text(createUnavailableReason)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .accessibilityIdentifier("shared-plan-create-unavailable-reason")
                        }
                        secondary(Text("Join with a Link", tableName: "SharedPlans", comment: "Intro secondary button"))
                    } else {
                        if let onSignIn {
                            SharedPlanPrimaryButton(
                                title: String(localized: "Sign In", table: "SharedPlans", comment: "Intro primary button when signed out"),
                                systemImage: "person.crop.circle",
                                action: onSignIn
                            )
                            .accessibilityIdentifier("shared-plan-sign-in-button")
                        }
                        secondary(Text("I Have an Invite Link", tableName: "SharedPlans", comment: "Intro secondary button when signed out"))
                    }
                }
            }
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
            .padding(.top, 32)
            .padding(.bottom, 24)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .accessibilityIdentifier("shared-plan-empty-home")
    }

    private func secondary(_ title: Text) -> some View {
        Button(action: onJoin) {
            title
                .font(.body.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 50)
        }
        .buttonStyle(SharedPlanRowButtonStyle(font: .body.weight(.semibold)))
        .accessibilityIdentifier("shared-plan-join-button")
    }

    /// Wanted by Aoi, Ren and You · "Ren is buying all 3".
    static var sample: SharedPlanItemRowData {
        let palette = SharedPlanMemberIdentity.palette.count
        func member(_ id: String, _ name: String, _ color: Int) -> SharedPlanBoard.Member {
            SharedPlanBoard.Member(
                userID: id, displayName: name, avatarURL: nil, isActive: true,
                colorIndex: color % palette, monogram: String(name.prefix(1))
            )
        }
        let you = String(localized: "You", table: "SharedPlans", comment: "The person holding the phone, starting a sentence or on a chip")
        return SharedPlanItemRowData(
            wcID: 0,
            hash: "sample",
            style: .standard,
            name: String(localized: "New-release set", table: "SharedPlans", comment: "Meaning of an item preset"),
            priceText: SharedPlanText.yen(1000),
            showsAddPrice: false,
            chips: [
                .init(id: "aoi", member: member("aoi", "Aoi", 1), name: "Aoi", quantity: 1, isFullyBought: false, isMe: false),
                .init(id: "ren", member: member("ren", "Ren", 2), name: "Ren", quantity: 1, isFullyBought: false, isMe: false),
                .init(id: "me", member: member("me", you, 0), name: you, quantity: 1, isFullyBought: false, isMe: true),
            ],
            showsMeToo: false,
            glyph: .buying,
            statusText: String(localized: "\("Ren") is buying all \(3)", table: "SharedPlans", comment: "Item status: one person is buying every copy, three or more"),
            isUnsent: false,
            isJustChanged: false,
            verb: nil,
            isTicked: false,
            canEdit: true,
            disabledReason: nil,
            accessibilityLabel: "",
            highlightGeneration: 0,
            removedBy: nil
        )
    }
}

/// Your own wants, circle by circle (design §5.13, Your wants).
struct SharedPlanYourWantsScreen: View {
    let model: SharedPlanPlanModel
    let openCircle: (Int) -> Void
    @State private var actions: SharedPlanActionCenter
    @State private var openItem: SharedPlanItemReference?

    init(model: SharedPlanPlanModel, openCircle: @escaping (Int) -> Void) {
        self.model = model
        self.openCircle = openCircle
        _actions = State(initialValue: SharedPlanActionCenter(
            store: model.store,
            planID: model.planID,
            board: { [weak model] in model?.board }
        ))
    }

    var body: some View {
        Group {
            if let board = model.board {
                SharedPlanList(content: content(board), handlers: handlers(), accessibilityIdentifier: "shared-plan-your-wants")
                    .ignoresSafeArea(.container, edges: .vertical)
            } else {
                SharedPlanSkeleton()
            }
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(String(localized: "Your wants", table: "SharedPlans", comment: "Row and page title: the items you want"))
        .navigationBarTitleDisplayMode(.inline)
        .sharedPlanActions(actions)
        .sheet(item: $openItem) { reference in
            SharedPlanItemSheet(model: model, reference: reference)
        }
    }

    private func content(_ board: SharedPlanBoard) -> SharedPlanListContent {
        let context = model.context
        var sections: [SharedPlanListContent.Section] = []
        for circle in board.circles {
            let mine = circle.items.filter { $0.wants.contains { $0.requesterUserID == board.me } }
            guard !mine.isEmpty else { continue }
            let wcID = circle.key.wcID
            var rows: [SharedPlanListContent.Row] = [.init(
                id: "circle:\(wcID)",
                content: .circle(SharedPlanCircleRowData(
                    wcID: wcID,
                    name: model.circleName(wcID),
                    detail: SharedPlanBoardRows.circleDetail(model.catalog(wcID), otherComiket: model.otherComiket),
                    isSoldOut: circle.soldOut != nil,
                    itemCount: circle.items.count,
                    hasCut: model.directory.cuts[wcID] != nil,
                    accessibilityLabel: model.circleName(wcID)
                )),
                isNavigable: true
            )]
            for item in mine {
                let data = SharedPlanBoardRows.itemRow(item, in: circle, board: board, context: context)
                rows.append(.init(id: data.id, content: .item(data), isNavigable: false))
            }
            sections.append(.init(id: "circle:\(wcID)", kind: .card, rows: rows))
        }
        return SharedPlanListContent(sections: sections)
    }

    private func handlers() -> SharedPlanListHandlers {
        var handlers = SharedPlanItemHandlers.make(model: model, actions: actions) { openItem = $0 }
        let itemSelect = handlers.select
        handlers.select = { id in
            if id.hasPrefix("circle:"), let wcID = Int(id.split(separator: ":").last ?? "") {
                openCircle(wcID)
            } else {
                itemSelect(id)
            }
        }
        return handlers
    }
}
