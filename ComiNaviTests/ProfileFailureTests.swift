@testable import ComiNavi
import XCTest

final class ProfileFailureTests: XCTestCase {
    func testAServerMessageIsNeverShown() {
        let error = CominaviServiceError.server(code: "internal", message: "pq: deadlock detected", status: 500)

        XCTAssertEqual(
            ProfileFailure.message(for: error, after: .signOut),
            String(localized: "You weren't signed out. Try again.", table: "Profile")
        )
        XCTAssertNil(ProfileFailure.detail(for: error))
    }

    func testAnUnexpectedSystemErrorSaysWhatDidNotHappen() {
        let error = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError)

        XCTAssertEqual(
            ProfileFailure.message(for: error, after: .deleteAccount),
            String(localized: "Your account wasn't deleted. Try again.", table: "Profile")
        )
    }

    func testBeingOfflineIsSaidPlainly() {
        let offline = String(localized: "You're offline. Connect to the internet and try again.", table: "Profile")

        XCTAssertEqual(ProfileFailure.message(for: URLError(.notConnectedToInternet), after: .linkCirclems), offline)
        XCTAssertEqual(ProfileFailure.detail(for: URLError(.timedOut)), offline)
        XCTAssertNil(ProfileFailure.detail(for: URLError(.badServerResponse)))
    }

    func testErrorsTheAppWordsItselfKeepTheirText() {
        XCTAssertEqual(
            ProfileFailure.message(for: CominaviServiceError.logoutPending, after: .signOut),
            CominaviServiceError.logoutPending.errorDescription
        )
        XCTAssertEqual(
            ProfileFailure.message(for: ProfileError.notSavedOnDevice, after: .discardChanges),
            ProfileError.notSavedOnDevice.errorDescription
        )
    }
}
