@testable import ComiNavi
import XCTest

/// The service answers a refusal with a stable code and an English message.
/// Screens show `localizedDescription`, so the text has to come from the
/// code, in the person's language, and never from the message.
final class CominaviServiceErrorTests: XCTestCase {
    private let serviceEnglish = "English text that only the service wrote."

    /// Every text a Shared Plan refusal can show, with the table it is in.
    private let sharedPlanTexts: [(key: String, table: String?)] = [
        ("This plan is full (%lld people).", "SharedPlans"),
        ("You cannot rejoin with this invitation. Ask the owner to invite you again.", nil),
        ("Only the plan's owner can do this.", nil),
        ("Someone else updated this plan. Review your remaining changes.", nil),
        ("Plan not found.", nil),
        ("You can have up to 50 active plans for this Comiket.", nil),
        ("This invitation link is not valid.", nil),
        ("The invitation was created, but its link cannot be shown again for security. Create a new invitation.", nil),
        ("Something went wrong on ComiNavi's side. Please try again.", nil),
    ]

    func testSharedPlanRefusalsUseTheAppsTextForTheirCode() {
        func server(_ code: String, _ status: Int) -> CominaviServiceError {
            .server(code: code, message: serviceEnglish, status: status)
        }
        let general = String(localized: "Something went wrong on ComiNavi's side. Please try again.")
        let expected: [(CominaviServiceError, String)] = [
            (
                server("member_limit", 409),
                String(localized: "This plan is full (\(SharedPlanInviteLink.memberLimit) people).", table: "SharedPlans")
            ),
            (server("plan_membership_revoked", 403), SharedPlanError.removedMember.localizedDescription),
            (
                .planOwnerRequired(code: "plan_owner_required", message: serviceEnglish),
                String(localized: "Only the plan's owner can do this.")
            ),
            (
                .revisionConflict(
                    code: "plan_revision_conflict",
                    message: serviceEnglish,
                    currentRevision: 4,
                    currentPlan: nil
                ),
                SharedPlanError.revisionConflict.localizedDescription
            ),
            (server("plan_not_found", 404), SharedPlanError.planNotFound.localizedDescription),
            (server("active_plan_limit", 409), SharedPlanError.planLimitReached(comiketNo: 109).localizedDescription),
            (server("invitation_unavailable", 404), SharedPlanError.invalidInvite.localizedDescription),
            (
                .invitationTokenAlreadyReturned(message: serviceEnglish, invitationID: "i"),
                SharedPlanError.invitationTokenAlreadyReturned(invitationID: "i").localizedDescription
            ),
            // A code with no text of its own, here and in a conflict of
            // something that is not a plan.
            (server("ledger_contention", 503), general),
            (
                .revisionConflict(
                    code: "profile_revision_conflict",
                    message: serviceEnglish,
                    currentRevision: nil,
                    currentPlan: nil
                ),
                general
            ),
        ]
        for (error, text) in expected {
            XCTAssertEqual(error.errorDescription, text, "\(error)")
            XCTAssertEqual(error.localizedDescription, text, "\(error)")
            XCTAssertFalse(text.isEmpty)
            XCTAssertFalse(text.contains(serviceEnglish), "\(error)")
        }
    }

    func testTheCodesThatHadTextKeepIt() {
        XCTAssertEqual(
            CominaviServiceError.server(code: "circlems_favorite_sync_failed", message: serviceEnglish, status: 502)
                .errorDescription,
            String(localized: "Favorites weren't copied to Circle.ms. Please try again.")
        )
        XCTAssertEqual(
            CominaviServiceError.server(code: "sign_in_not_allowlisted", message: serviceEnglish, status: 403)
                .errorDescription,
            String(localized: "This account isn't on the ComiNavi invite list. Sign in with Circle.ms instead.")
        )
    }

    /// The test host runs in English, so the other languages are read from
    /// the app's compiled catalogs.
    func testEveryRefusalTextIsTranslated() throws {
        for language in ["ja", "ko", "zh-Hans", "zh-Hant"] {
            let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"), language)
            let bundle = try XCTUnwrap(Bundle(path: path), language)
            for (key, table) in sharedPlanTexts {
                let missing = "\u{1}"
                let value = bundle.localizedString(forKey: key, value: missing, table: table)
                XCTAssertNotEqual(value, missing, "\(language) has no text for: \(key)")
                XCTAssertNotEqual(value, key, "\(language) shows the English for: \(key)")
            }
        }
    }
}
