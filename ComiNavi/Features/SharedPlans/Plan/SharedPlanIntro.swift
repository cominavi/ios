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
                        secondary(Text("Join with an Invite Link", tableName: "SharedPlans", comment: "Intro secondary button"))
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
