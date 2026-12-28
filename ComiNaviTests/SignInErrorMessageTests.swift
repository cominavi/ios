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

    func testSingleShotBrowserContinuationIgnoresDuplicateSuccessCallback() async throws {
        let firstURL = try XCTUnwrap(URL(string: "cominavi://oauth/circlems/landing?step=1"))
        let secondURL = try XCTUnwrap(URL(string: "cominavi://oauth/circlems/landing?step=2"))
        var results: [Bool] = []

        let resolved = try await withCheckedThrowingContinuation { continuation in
            let gate = SingleShotBrowserContinuation(continuation)
            results.append(gate.resume(responseURL: firstURL, error: nil))
            results.append(gate.resume(responseURL: secondURL, error: nil))
            results.append(gate.resume(responseURL: nil, error: URLError(.cancelled)))
        }

        XCTAssertEqual(resolved, firstURL)
        XCTAssertEqual(results, [true, false, false])
    }

    func testSingleShotBrowserContinuationIgnoresLateURLAfterErrorCallback() async throws {
        let landingURL = try XCTUnwrap(URL(string: "cominavi://oauth/circlems/landing"))
        var results: [Bool] = []

        do {
            _ = try await withCheckedThrowingContinuation { continuation in
                let gate = SingleShotBrowserContinuation(continuation)
                results.append(gate.resume(responseURL: nil, error: URLError(.cancelled)))
                results.append(gate.resume(responseURL: landingURL, error: nil))
            }
            XCTFail("Expected URLError.cancelled")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .cancelled)
        }

        XCTAssertEqual(results, [true, false])
    }

    func testSingleShotBrowserContinuationThrowsInvalidResponseWhenBothNil() async {
        var results: [Bool] = []

        do {
            _ = try await withCheckedThrowingContinuation { continuation in
                let gate = SingleShotBrowserContinuation(continuation)
                results.append(gate.resume(responseURL: nil, error: nil))
                results.append(gate.resume(responseURL: nil, error: URLError(.timedOut)))
            }
            XCTFail("Expected CominaviServiceError.invalidResponse")
        } catch let error as CominaviServiceError {
            guard case .invalidResponse = error else {
                XCTFail("Expected invalidResponse, got \(error)")
                return
            }
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        XCTAssertEqual(results, [true, false])
    }
}
