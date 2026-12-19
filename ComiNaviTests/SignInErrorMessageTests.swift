import Foundation
import XCTest
@testable import ComiNavi

/// "Couldn't sign in" says what went wrong in the person's words, never
/// "NSURLErrorDomain error -1009" (cominavi/cominavi#110 PA26).
final class SignInErrorMessageTests: XCTestCase {
    private let offline = String(localized: "You're offline. Connect to the internet and try again.")
    private let unreachable = String(localized: "ComiNavi couldn't reach its server. Try again in a moment.")

    func testNoConnectionSaysOffline() {
        XCTAssertEqual(SignInViewModel.message(for: URLError(.notConnectedToInternet)), offline)
        XCTAssertEqual(SignInViewModel.message(for: URLError(.networkConnectionLost)), offline)
    }

    func testABridgedNetworkErrorSaysOffline() {
        let error = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)
        XCTAssertEqual(SignInViewModel.message(for: error), offline)
    }

    func testAServerOutOfReachSaysSo() {
        XCTAssertEqual(SignInViewModel.message(for: URLError(.timedOut)), unreachable)
        XCTAssertEqual(SignInViewModel.message(for: URLError(.cannotConnectToHost)), unreachable)
    }

    func testOtherErrorsKeepTheirOwnWords() {
        struct Refused: LocalizedError {
            var errorDescription: String? { "Circle.ms refused the sign-in." }
        }
        XCTAssertEqual(SignInViewModel.message(for: Refused()), "Circle.ms refused the sign-in.")
    }
}
