@testable import ComiNavi
import XCTest

final class SharedPlanCircleSearchTests: XCTestCase {
    private let search = SharedPlanCircleSearch(entries: [
        .init(wcID: 1, day: 1, blockName: "A", spaceNumber: 4, subspace: 0, name: "QP:flapper", kana: "キューピーフラッパー", penName: "小原トメ太"), // l10n-allow-cjk
        .init(wcID: 2, day: 1, blockName: "A", spaceNumber: 4, subspace: 1, name: "Flap Works", kana: nil, penName: "Mika"),
        .init(wcID: 3, day: 2, blockName: "a", spaceNumber: 4, subspace: 0, name: "Another Flap", kana: nil, penName: nil),
        .init(wcID: 4, day: 2, blockName: "シ", spaceNumber: 12, subspace: 0, name: "きのこのみ", kana: "キノコノミ", penName: "kinoko"), // l10n-allow-cjk
        .init(wcID: 5, day: 2, blockName: "B", spaceNumber: 7, subspace: 0, isCombinedAB: true, name: "Both Sides", kana: nil, penName: nil),
    ])

    func testASpaceComesFirstAndItsBlockKeepsItsCase() {
        XCTAssertEqual(search.results(for: "A04"), [1, 2])
        XCTAssertEqual(search.results(for: "A04a"), [1])
        XCTAssertEqual(search.results(for: "東A04b"), [2]) // l10n-allow-cjk
        // Only block "a" has a lower-case name, so it wins over "A".
        XCTAssertEqual(search.results(for: "a04"), [3])
    }

    func testACircleOnBothSidesMatchesEitherSide() {
        XCTAssertEqual(search.results(for: "B07a"), [5])
        XCTAssertEqual(search.results(for: "B07b"), [5])
    }

    func testANameThatStartsWithTheQueryComesBeforeOneThatContainsIt() {
        XCTAssertEqual(search.results(for: "flap"), [2, 1, 3])
        XCTAssertEqual(search.results(for: "qp"), [1])
    }

    func testKanaPenNameAndEveryWordMatch() {
        // Hiragana finds the katakana reading, and the reverse.
        XCTAssertEqual(search.results(for: "きのこ"), [4]) // l10n-allow-cjk
        XCTAssertEqual(search.results(for: "キューピー"), [1]) // l10n-allow-cjk
        XCTAssertEqual(search.results(for: "Kinoko"), [4])
        XCTAssertEqual(search.results(for: "flap mika"), [2])
        XCTAssertEqual(search.results(for: "  "), [])
    }

    func testResultsStopAtTheLimit() {
        let many = SharedPlanCircleSearch(
            entries: (1 ... 80).map {
                .init(wcID: $0, day: 1, blockName: "B", spaceNumber: $0, subspace: 0, name: "Circle \($0)", kana: nil, penName: nil)
            },
            limit: 50
        )
        XCTAssertEqual(many.results(for: "circle").count, 50)
        XCTAssertEqual(many.results(for: "circle").first, 1)
    }
}
