import XCTest
@testable import ComiNavi

final class FullWidthLatinTests: XCTestCase {
    func testFoldsLatinAndTheSpaceBetweenLatinWords() {
        XCTAssertEqual(FullWidthLatin.folded("ｃｏｌｏｒｆｕｌ\u{3000}ｒａｂｂｉｔｓ"), "colorful rabbits")
        XCTAssertEqual(FullWidthLatin.folded("ＭｉＮａ・Ｃｈａｎ ｉｎ Ｔｈｅ"), "MiNa・Chan in The")
        XCTAssertEqual(FullWidthLatin.folded("２０２４年"), "2024年")
    }

    func testKeepsKanaKanjiAndTheSpaceBetweenThem() {
        XCTAssertEqual(FullWidthLatin.folded("やんやんよ"), "やんやんよ")
        XCTAssertEqual(FullWidthLatin.folded("畑下\u{3000}田んぼ"), "畑下\u{3000}田んぼ")
        XCTAssertEqual(FullWidthLatin.folded("ＡＢＣ\u{3000}サークル"), "ABC\u{3000}サークル")
        XCTAssertEqual(FullWidthLatin.folded("ｶﾀｶﾅ"), "ｶﾀｶﾅ")
    }
}

final class JapaneseTextTests: XCTestCase {
    func testKanaWithoutHangulIsJapanese() {
        XCTAssertTrue(JapaneseText.isLikely("サンプルを一枚だけ先に載せます。"))
        XCTAssertTrue(JapaneseText.isLikely("C104 1日目 西あ02a お品書き"))
        XCTAssertTrue(JapaneseText.isLikely("ｶﾀｶﾅ"))
    }

    func testHangulOrKanjiAloneIsNot() {
        XCTAssertFalse(JapaneseText.isLikely("신간 세트"))
        XCTAssertFalse(JapaneseText.isLikely("新刊セット 신간"))
        XCTAssertFalse(JapaneseText.isLikely("新刊"))
        XCTAssertFalse(JapaneseText.isLikely("New book"))
    }
}
