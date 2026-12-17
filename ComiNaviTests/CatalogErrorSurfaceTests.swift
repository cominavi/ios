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

    /// In every language, a reason that ends with "Please try again." hides
    /// the advice line: the failed catalog said 请重试 and then 请再试一次
    /// when the two translations differed. `Scripts/check-xcstrings.sh`
    /// checks every such string; these are the ones the catalog shows.
    func testTranslatedReasonsThatSayTheAdviceHideIt() throws {
        let reasons = [
            "The catalog download was incomplete. Please try again.",
            "The catalog download could not be resumed. Please try again.",
            "Favorites weren't copied to Circle.ms. Please try again.",
            "Something went wrong on ComiNavi's side. Please try again.",
        ]
        for language in ["en", "ja", "ko", "zh-Hans", "zh-Hant"] {
            let path = try XCTUnwrap(
                Bundle.main.path(forResource: language, ofType: "lproj"),
                "No \(language) localization in the app bundle."
            )
            let bundle = try XCTUnwrap(Bundle(path: path))
            let advice = bundle.localizedString(forKey: "Please try again.", value: nil, table: nil)
            for reason in reasons {
                let translated = bundle.localizedString(forKey: reason, value: nil, table: nil)
                XCTAssertFalse(
                    Surface.showsAdvice(advice, after: translated),
                    "\(language) \"\(translated)\" does not contain \"\(advice)\"."
                )
            }
        }
    }
}
