@testable import ComiNavi
import XCTest

/// Design §9.8: saving a note keeps what friends wrote since you began.
final class SharedPlanMemoMergeTests: XCTestCase {
    private func merged(base: String, draft: String, current: String) -> String {
        guard let splice = SharedPlanMemoMerge.rebase(base: base, draft: draft, current: current)
        else { return current }
        var scalars = Array(current.unicodeScalars)
        scalars.replaceSubrange(
            splice.index..<(splice.index + splice.deleteCount),
            with: Array(splice.text.unicodeScalars)
        )
        var view = String.UnicodeScalarView()
        view.append(contentsOf: scalars)
        return String(view)
    }

    func testSpliceIsTheChangedMiddle() {
        XCTAssertEqual(
            SharedPlanMemoMerge.splice(from: "新刊2冊", to: "新刊3冊"),
            SharedPlanMemoSplice(index: 2, deleteCount: 1, text: "3")
        )
        XCTAssertNil(SharedPlanMemoMerge.splice(from: "same", to: "same"))
        XCTAssertEqual(
            SharedPlanMemoMerge.splice(from: "", to: "列に並ぶ"),
            SharedPlanMemoSplice(index: 0, deleteCount: 0, text: "列に並ぶ")
        )
    }

    func testAFriendsTextElsewhereSurvives() {
        // Ren added a line at the end while Mika edited the start.
        XCTAssertEqual(
            merged(base: "10時に集合\n", draft: "9時半に集合\n", current: "10時に集合\nRenは東7\n"),
            "9時半に集合\nRenは東7\n"
        )
        // Ren edited the start while Mika added at the end.
        XCTAssertEqual(
            merged(base: "10時に集合\n", draft: "10時に集合\n新刊は2冊\n", current: "9時に集合\n"),
            "9時に集合\n新刊は2冊\n"
        )
    }

    func testOverlappingEditsKeepTheFriendsText() {
        // Both replaced the same word.
        XCTAssertEqual(
            merged(base: "集合は西1", draft: "集合は西2", current: "集合は東7"),
            "集合は東72"
        )
        // Ren typed inside the part Mika replaced: his text stays after hers.
        XCTAssertEqual(
            merged(base: "abcdef", draft: "aXf", current: "abcYef"),
            "aXYf"
        )
    }

    func testAnEditBetweenTwoOfAFriendsEditsKeepsItsPlace() {
        XCTAssertEqual(
            merged(base: "西1 列 13時", draft: "西1 壁 13時", current: "東7 列 14時"),
            "東7 壁 14時"
        )
    }

    func testTextAFriendDeletedIsNotDeletedTwice() {
        // Ren removed "現金のみ " while Mika rewrote that line.
        XCTAssertEqual(
            merged(base: "現金のみ 列は壁側", draft: "カード可 列は壁側", current: "列は壁側"),
            "カード可列は壁側"
        )
    }

    func testNothingToSaveWhenTheDraftIsTheBase() {
        XCTAssertNil(SharedPlanMemoMerge.rebase(base: "a", draft: "a", current: "ab"))
        // Both deleted the same word.
        XCTAssertNil(SharedPlanMemoMerge.rebase(base: "abc", draft: "ac", current: "ac"))
        XCTAssertEqual(
            SharedPlanMemoMerge.rebase(base: "a", draft: "ab", current: "a"),
            SharedPlanMemoSplice(index: 1, deleteCount: 0, text: "b")
        )
    }
}
