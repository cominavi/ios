@testable import ComiNavi
import UIKit
import XCTest

final class ProfileNameEditorTests: XCTestCase {
    func testAnEmptyNameGoesBackAndSaysWhyUntilThePersonTypes() {
        var editor = ProfileNameEditor(saved: "Mika")
        editor.edit("")

        // Return ends editing on an empty name; leaving restores it.
        XCTAssertFalse(editor.ignoresReturn)
        XCTAssertNil(editor.commit(saved: "Mika"))
        XCTAssertEqual(editor.draft, "Mika")
        XCTAssertEqual(editor.message, .nameEmpty)

        // The field echoing the restored text is not typing.
        editor.edit("Mika")
        XCTAssertEqual(editor.message, .nameEmpty)
        editor.savedNameChanged(to: "Mika")
        XCTAssertEqual(editor.message, .nameEmpty)

        editor.edit("Mik")
        XCTAssertNil(editor.message)
    }

    func testReturnDoesNothingWhileTheNameIsTooLongAndLeavingRestoresIt() {
        let long = String(repeating: "あ", count: ProfileNameRules.maximumLength + 1)
        var editor = ProfileNameEditor(saved: "Mika")
        editor.edit(long)

        // Return keeps the field: the draft and the keyboard stay.
        XCTAssertTrue(editor.ignoresReturn)
        XCTAssertEqual(editor.draft, long)
        XCTAssertNil(editor.message)

        // Shortened to the limit, Return ends editing again.
        editor.edit(String(long.dropLast()))
        XCTAssertFalse(editor.ignoresReturn)
        editor.edit(long)

        // Leaving some other way restores the saved name and says why.
        XCTAssertNil(editor.commit(saved: "Mika"))
        XCTAssertEqual(editor.draft, "Mika")
        XCTAssertEqual(editor.message, .nameTooLong)
    }

    func testAValidNameIsTrimmedAndSentOnlyWhenItChanged() {
        var editor = ProfileNameEditor(saved: "Mika")
        editor.edit("  Mika ")
        XCTAssertNil(editor.commit(saved: "Mika"))
        XCTAssertEqual(editor.draft, "Mika")

        editor.edit(" Aoi ")
        XCTAssertEqual(editor.commit(saved: "Mika"), "Aoi")
        XCTAssertEqual(editor.draft, "Aoi")
    }

    func testFocusLossThenLeavingThePageSendsTheNameOnce() {
        var editor = ProfileNameEditor(saved: "Mika")
        editor.edit("Mikako")

        // The field lost focus, then the page closed: one save, not two.
        XCTAssertEqual(editor.commit(saved: "Mika"), "Mikako")
        XCTAssertFalse(editor.hasUnsavedEdits)
        XCTAssertNil(editor.commit(saved: "Mika"))

        // Typing again makes the next commit count.
        editor.edit("Mikako!")
        XCTAssertTrue(editor.hasUnsavedEdits)
        XCTAssertEqual(editor.commit(saved: "Mikako"), "Mikako!")
    }

    func testLeavingWithoutTypingSaysNothingEvenWithoutASavedName() {
        // A session without a profile has no name; opening and leaving
        // Account must not report an empty name.
        var editor = ProfileNameEditor(saved: "")
        XCTAssertNil(editor.commit(saved: ""))
        XCTAssertNil(editor.message)
    }

    func testEscapeRestoresTheSavedNameAndClearsTheMessage() {
        var editor = ProfileNameEditor(saved: "Mika")
        editor.edit("")
        _ = editor.commit(saved: "Mika")

        editor.restore(saved: "Mika")

        XCTAssertEqual(editor.draft, "Mika")
        XCTAssertNil(editor.message)
    }

    @MainActor
    func testCaretMovesToEndOfNonASCIINameWithoutUTF8IndexMismatch() throws {
        let name = "東風・みか🎨"
        let field = UITextField()
        field.text = name
        field.selectedTextRange = field.textRange(
            from: field.beginningOfDocument,
            to: field.beginningOfDocument
        )

        XCTAssertTrue(ActiveTextFieldCaret.moveToEnd(of: field))

        let range = try XCTUnwrap(field.selectedTextRange)
        XCTAssertTrue(range.isEmpty)
        XCTAssertEqual(
            field.offset(from: field.beginningOfDocument, to: range.start),
            (name as NSString).length
        )
    }
}
