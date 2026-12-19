import Foundation
import XCTest
@testable import ComiNavi

/// The hero titles of the catalog surfaces break only between phrases in
/// Japanese, Chinese and Korean: "カタログを / 開いています…", not
/// "カタログを開いて / います…" (docs/design-system.md, CJK).
final class PhraseBreakingTests: XCTestCase {
    private let boundary = PhraseText.boundary

    func testATitleWithoutAMarkIsOnePhrase() {
        XCTAssertEqual(PhraseText.phrases(of: "Opening catalog…"), ["Opening catalog…"])
        XCTAssertEqual(PhraseText.phrases(of: "Catalog unavailable"), ["Catalog unavailable"])
    }

    func testMarksSplitATitleIntoPhrases() {
        XCTAssertEqual(
            PhraseText.phrases(of: "利用できる\(boundary)カタログを\(boundary)検索中…"),
            ["利用できる", "カタログを", "検索中…"]
        )
        XCTAssertEqual(PhraseText.phrases(of: "\(boundary)目录\(boundary)\(boundary)不可用"), ["目录", "不可用"])
        // A Korean phrase keeps the space after it, so phrases that share a
        // row stay apart.
        XCTAssertEqual(
            PhraseText.phrases(of: "카탈로그를 \(boundary)이용할 수 없습니다"),
            ["카탈로그를 ", "이용할 수 없습니다"]
        )
    }

    /// A title that breaks at its spaces keeps each space with the word
    /// before it, and a name such as "Circle.ms" stays one word.
    func testWordsKeepTheirSpaces() {
        XCTAssertEqual(PhraseText.words(of: "关联 Circle.ms 账户"), ["关联 ", "Circle.ms ", "账户"])
        XCTAssertEqual(PhraseText.words(of: "Link Circle.ms Account"), ["Link ", "Circle.ms ", "Account"])
        XCTAssertEqual(PhraseText.words(of: "Circle.msアカウントを連携"), ["Circle.msアカウントを連携"])
        XCTAssertEqual(PhraseText.words(of: ""), [""])
    }

    /// A title used outside `PhraseText`, as a label or a message, drops its
    /// marks and keeps everything else.
    func testATitleOutsidePhraseTextDropsItsMarks() {
        XCTAssertEqual("カタログを\(boundary)開いています…".withoutPhraseMarks, "カタログを開いています…")
        XCTAssertEqual("카탈로그를 \(boundary)이용할 수 없습니다".withoutPhraseMarks, "카탈로그를 이용할 수 없습니다")
        XCTAssertEqual("Opening catalog…".withoutPhraseMarks, "Opening catalog…")
    }

    /// A phrase that does not fit after the one before it starts a row.
    func testAPhraseThatDoesNotFitStartsTheNextRow() {
        // "カタログを" and "開いています…" do not fit on one row together.
        XCTAssertEqual(PhraseRowsLayout.rows(widths: [170, 238], maxWidth: 353), [0..<1, 1..<2])
        // On a wider screen, they do.
        XCTAssertEqual(PhraseRowsLayout.rows(widths: [170, 238], maxWidth: 500), [0..<2])
        XCTAssertEqual(
            PhraseRowsLayout.rows(widths: [100, 100, 100, 200], maxWidth: 320),
            [0..<3, 3..<4]
        )
    }

    /// A phrase wider than a row still gets a row of its own.
    func testAPhraseWiderThanARowTakesARowOfItsOwn() {
        XCTAssertEqual(PhraseRowsLayout.rows(widths: [400, 50], maxWidth: 300), [0..<1, 1..<2])
        XCTAssertEqual(PhraseRowsLayout.rows(widths: [50, 400], maxWidth: 300), [0..<1, 1..<2])
        XCTAssertEqual(PhraseRowsLayout.rows(widths: [], maxWidth: 300), [])
    }

    /// Every hero title of the catalog surfaces marks its phrases in
    /// Japanese and Chinese, which break between any two characters, and in
    /// Korean, where the system kept "이용할" and moved "수" down.
    func testCatalogTitlesMarkTheirPhrasesInJapaneseChineseAndKorean() throws {
        let titles = [
            "Opening catalog…",
            "Downloading catalog…",
            "Catalog unavailable",
            "Finding available catalogs…",
            "Deleting your account",
        ]
        for language in ["ja", "ko", "zh-Hans", "zh-Hant"] {
            let path = try XCTUnwrap(
                Bundle.main.path(forResource: language, ofType: "lproj"),
                "No \(language) localization in the app bundle."
            )
            let bundle = try XCTUnwrap(Bundle(path: path))
            for title in titles {
                let translated = bundle.localizedString(forKey: title, value: nil, table: nil)
                XCTAssertNotEqual(translated, title, "\(language) has no \"\(title)\".")
                // A title that fits on one line at the default size still
                // needs its mark, so that larger sizes break at a phrase.
                let phrases = translated.split(
                    separator: boundary,
                    omittingEmptySubsequences: false
                )
                XCTAssertGreaterThanOrEqual(
                    phrases.count, 2,
                    "\(language) \"\(translated)\" marks no phrase boundary."
                )
                XCTAssertFalse(
                    phrases.contains { $0.isEmpty },
                    "\(language) \"\(translated)\" has an empty phrase."
                )
            }
        }
    }

    /// The Sign Out sheet's title is a `PhraseText`. Its Japanese marks the
    /// break before the verb, so the title reads "ComiNaviから /
    /// ログアウトしますか？" and never leaves "か？" alone on a line (#110).
    func testTheJapaneseSignOutTitleBreaksBeforeItsVerb() throws {
        let path = try XCTUnwrap(Bundle.main.path(forResource: "ja", ofType: "lproj"))
        let bundle = try XCTUnwrap(Bundle(path: path))
        let title = bundle.localizedString(forKey: "Sign out of ComiNavi?", value: nil, table: "Profile")
        XCTAssertEqual(PhraseText.phrases(of: title), ["ComiNaviから", "ログアウトしますか？"])
    }
}
