@testable import ComiNavi
import XCTest

/// Locks the item key of design §3.1. Sold-out and price marks are stored
/// under its hash, so changing any expectation here loses marks written by
/// earlier app versions.
final class SharedPlanItemKeyTests: XCTestCase {
    func testKeyVectors() {
        let vectors: [(String, String)] = [
            ("新刊 セット", "新刊セット"),
            ("新刊セット", "新刊セット"),
            ("ＮＥＷ　Book", "newbook"),
            ("ｱｸｽﾀ", "アクスタ"),
            ("あくすた", "あくすた"),
            ("  Acrylic\tStand\n", "acrylicstand"),
            ("\u{30AB}\u{3099}", "\u{30AC}"), // decomposed カ + U+3099 composes under NFC
            ("Ｃ１０４ 新刊", "c104新刊"),
        ]
        for (input, expected) in vectors {
            XCTAssertEqual(SharedPlanItemKey.key(for: input), expected, "key of \(input)")
        }
    }

    func testHashIsTwelveHexCharactersAndPriceSplitsIt() {
        let key = SharedPlanItemKey.key(for: "新刊")
        let plain = SharedPlanItemKey.hash(key: key, splitPrice: nil)
        let at500 = SharedPlanItemKey.hash(key: key, splitPrice: 500)
        let at1000 = SharedPlanItemKey.hash(key: key, splitPrice: 1_000)

        XCTAssertEqual(plain.count, 12)
        XCTAssertTrue(plain.allSatisfy { $0.isHexDigit && !$0.isUppercase })
        XCTAssertEqual(Set([plain, at500, at1000]).count, 3)
        // The same name typed with a space keeps the same hash, so its marks hold.
        XCTAssertEqual(
            SharedPlanItemKey.hash(key: SharedPlanItemKey.key(for: "新 刊"), splitPrice: nil),
            plain
        )
        // SHA-256("newbook") starts with these six bytes.
        XCTAssertEqual(SharedPlanItemKey.hash(key: "newbook", splitPrice: nil), "b615ab77210a")
    }

    func testDisplayNameFoldsFullWidthASCIIOnly() {
        XCTAssertEqual(SharedPlanItemKey.displayName("ＱＰ：ｆｌａｐｐｅｒ"), "QP:flapper")
        XCTAssertEqual(SharedPlanItemKey.displayName("新刊　セット"), "新刊 セット")
        XCTAssertEqual(SharedPlanItemKey.displayName("ｱｸｽﾀ"), "ｱｸｽﾀ")
    }

    func testLooseMatching() {
        XCTAssertTrue(SharedPlanItemKey.looselyMatches("新刊セット", "新刊 セット"))
        XCTAssertTrue(SharedPlanItemKey.looselyMatches("あくすた", "アクスタ"))
        XCTAssertTrue(SharedPlanItemKey.looselyMatches("新刊", "新刊セット"))
        XCTAssertTrue(SharedPlanItemKey.looselyMatches("【新刊】", "新刊"))
        XCTAssertTrue(SharedPlanItemKey.looselyMatches("C104新刊セット", "新刊セット"))
        // One character is too short to count as containment.
        XCTAssertFalse(SharedPlanItemKey.looselyMatches("本", "本セット"))
        XCTAssertTrue(SharedPlanItemKey.looselyMatches("本", "本"))
        XCTAssertFalse(SharedPlanItemKey.looselyMatches("新刊", "既刊"))
        XCTAssertFalse(SharedPlanItemKey.looselyMatches("!!", "??"))
    }
}
