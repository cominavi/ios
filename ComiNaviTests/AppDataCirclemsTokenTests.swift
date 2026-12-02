import Foundation
import XCTest
@testable import ComiNavi

final class AppDataCirclemsTokenTests: XCTestCase {
    /// A direct Circle.ms request may use only an unexpired, non-blank
    /// provider access token. An expired token is unavailable; the app never
    /// rotates the provider refresh credential to obtain a new one here.
    func testOnlyAnUnexpiredNonBlankProviderAccessTokenIsAvailable() {
        let now = Date(timeIntervalSince1970: 1_786_435_200)
        let cases: [(name: String, token: String, expiresAt: Date?, expected: String)] = [
            ("unexpired", "  provider-access  ", now.addingTimeInterval(60), "provider-access"),
            ("expired", "expired-provider-access", now.addingTimeInterval(-1), ""),
            ("blank before expiry", " \n\t ", now.addingTimeInterval(60), ""),
            ("no expiry", "provider-access", nil, ""),
        ]
        for testCase in cases {
            let user = User(
                accessToken: testCase.token,
                accessTokenExpiresAt: testCase.expiresAt,
                refreshToken: "preserved-provider-refresh",
                userId: 42,
                nickname: "Circle.ms user",
                preferenceR18Enabled: false
            )
            XCTAssertEqual(
                AppData.availableCirclemsAccessToken(for: user, now: now),
                testCase.expected,
                testCase.name
            )
        }
    }
}
