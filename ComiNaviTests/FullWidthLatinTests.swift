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
