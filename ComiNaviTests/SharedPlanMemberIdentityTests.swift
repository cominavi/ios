@testable import ComiNavi
import XCTest

/// Design §3.8 and §5: member colours by join order, monograms, and every
/// label and fill pair the Shared Plans screens draw.
final class SharedPlanMemberIdentityTests: XCTestCase {
    func testEveryMemberFillCarriesWhiteTextAndEveryDarkTintStaysVisible() {
        for entry in SharedPlanMemberIdentity.palette {
            XCTAssertGreaterThanOrEqual(
                entry.fill.contrast(with: .white), 4.5,
                "white monogram on \(entry.name)"
            )
            let darkTint = entry.fill.mixed(withWhite: SharedPlanMemberIdentity.darkModeWhiteMix)
            XCTAssertGreaterThanOrEqual(
                darkTint.contrast(with: .darkCell), 3.0,
                "dark-mode ring of \(entry.name)"
            )
        }
    }

    func testFixedLabelAndFillPairs() {
        // Every lime fill carries a near-black label; white is never drawn on lime.
        XCTAssertGreaterThanOrEqual(SharedPlanRGB.nearBlack.contrast(with: .lime), 4.5)
        XCTAssertLessThan(SharedPlanRGB.white.contrast(with: .lime), 3.0)
        // Confirm buttons take the olive tint with a white glyph; olive is also accent text.
        XCTAssertGreaterThanOrEqual(SharedPlanRGB.white.contrast(with: .olive), 4.5)
        // The decision glyph on a light cell.
        XCTAssertGreaterThanOrEqual(SharedPlanRGB.decisionOrange.contrast(with: .white), 4.5)
        // Lime is the accent text colour in dark mode.
        XCTAssertGreaterThanOrEqual(SharedPlanRGB.lime.contrast(with: .darkCell), 4.5)
        // A primary capsule that is off still reads in both modes, and its
        // fill is no longer lime in light mode.
        XCTAssertGreaterThanOrEqual(SharedPlanRGB.disabledLabelLight.contrast(with: .disabledFillLight), 4.5)
        XCTAssertGreaterThanOrEqual(SharedPlanRGB.disabledLabelDark.contrast(with: .disabledFillDark), 4.5)
        XCTAssertLessThan(SharedPlanRGB.disabledFillLight.contrast(with: .lime), 3.0)
    }

    func testColoursFollowJoinOrderAndSurviveSomeoneLeaving() {
        let base = Date(timeIntervalSince1970: 1_000)
        let names = ["Mika", "Aoi", "Ren", "Hina", "Sora", "Yuki", "Kai", "Nao", "Rio"]
        var members = names.enumerated().map { index, name in
            member(name, joinedAt: base.addingTimeInterval(Double(index) * 60))
        }
        let before = SharedPlanMemberIdentity.colorIndices(members: members.shuffled())
        XCTAssertEqual(before["Mika"], 0)
        XCTAssertEqual(before["Yuki"], 5)
        // The ninth member wraps around the eight-colour palette.
        XCTAssertEqual(before["Rio"], 0)

        members[1] = member("Aoi", joinedAt: members[1].joinedAt, status: .removed)
        let after = SharedPlanMemberIdentity.colorIndices(members: members)
        XCTAssertEqual(after, before)
    }

    func testCollidingInitialsUseTwoGraphemesForActiveMembersOnly() {
        let base = Date(timeIntervalSince1970: 1_000)
        let monograms = SharedPlanMemberIdentity.monograms(members: [
            member("Aoi", joinedAt: base),
            member("ann", joinedAt: base.addingTimeInterval(1)),
            member("Ren", joinedAt: base.addingTimeInterval(2)),
            member("Rio", joinedAt: base.addingTimeInterval(3), status: .removed),
            member("桜子", joinedAt: base.addingTimeInterval(4)),
        ])
        XCTAssertEqual(monograms["Aoi"], "Ao")
        XCTAssertEqual(monograms["ann"], "an")
        XCTAssertEqual(monograms["Ren"], "R")
        XCTAssertEqual(monograms["Rio"], "R")
        XCTAssertEqual(monograms["桜子"], "桜")
    }

    private func member(
        _ name: String,
        joinedAt: Date,
        status: SharedPlanMembershipStatus = .active
    ) -> SharedPlanMember {
        SharedPlanMember(
            userID: name,
            displayName: name,
            avatarURL: nil,
            role: .editor,
            membershipStatus: status,
            joinedAt: joinedAt,
            removedAt: status == .removed ? joinedAt : nil
        )
    }
}
