import SwiftUI
import XCTest
@testable import ComiNavi

/// The catalog error shows the reason, then the advice, without saying the
/// advice twice when the reason already ends with it.
final class CatalogErrorSurfaceTests: XCTestCase {
    private typealias Surface = CatalogErrorSurface<EmptyView>

    func testAdviceFollowsAReasonThatDoesNotSayIt() {
        XCTAssertTrue(Surface.showsAdvice(
            "Please try again.",
            after: "The Internet connection appears to be offline."
        ))
    }

    func testAdviceIsNotRepeatedAfterAReasonThatSaysIt() {
        XCTAssertFalse(Surface.showsAdvice(
            "Please try again.",
            after: "The catalog download was incomplete. Please try again."
        ))
    }

    func testEmptyAdviceIsNotShown() {
        XCTAssertFalse(Surface.showsAdvice("", after: "Something went wrong."))
    }
}
