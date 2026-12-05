#if DEBUG
@testable import ComiNavi
import XCTest

/// Where a toast shows when a sheet with its own action center closes
/// (design §5.7).
@MainActor
final class SharedPlanActionCenterTests: XCTestCase {
    private func makeCenters() -> (screen: SharedPlanActionCenter, sheet: SharedPlanActionCenter) {
        let server = ScenarioSharedPlanServer(scenario: .team, restLatency: .zero)
        let store = SharedPlanStore(
            persistence: InMemorySharedPlanPersistence(),
            remote: server,
            syncRequestAuthorizer: server,
            syncConnector: server,
            actorUserID: { ScenarioCast.mika.userID }
        )
        let planID = ScenarioSeed.planA.id
        return (
            SharedPlanActionCenter(store: store, planID: planID, board: { nil }),
            SharedPlanActionCenter(store: store, planID: planID, board: { nil })
        )
    }

    func testClosingTheSheetMovesItsToastToThePresentingScreen() {
        let (screen, sheet) = makeCenters()
        sheet.explain("Shown over the sheet")
        XCTAssertEqual(sheet.undoOffer?.message, "Shown over the sheet")

        sheet.handOffToast(to: screen)
        XCTAssertNil(sheet.undoOffer)
        XCTAssertEqual(screen.undoOffer?.message, "Shown over the sheet")
    }

    /// An answer whose write finishes after the sheet closed offers its
    /// toast on the sheet's center, which is no longer on screen.
    func testAToastOfferedAfterTheSheetClosedShowsOnThePresentingScreen() {
        let (screen, sheet) = makeCenters()
        sheet.handOffToast(to: screen)

        sheet.explain("Offered late")
        XCTAssertNil(sheet.undoOffer)
        XCTAssertEqual(screen.undoOffer?.message, "Offered late")
    }
}
#endif
