@testable import ComiNavi
import XCTest

final class ProfileChangeQueueTests: XCTestCase {
    private let userID = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"

    func testNewerChangeReplacesOnlyAnUnsentChangeOfTheSameSubject() {
        var queue = ProfileChangeQueue()
        queue.enqueue(.displayName("A", userID: userID))
        queue.enqueue(.displayName("B", userID: userID))
        XCTAssertEqual(queue.changes.map(\.displayName), ["B"])

        queue.markSent(queue.changes[0].requestID, baseRevision: 4)
        queue.enqueue(.displayName("C", userID: userID))
        XCTAssertEqual(queue.changes.map(\.displayName), ["B", "C"])
        XCTAssertEqual(queue.latest(.name)?.displayName, "C")
        XCTAssertEqual(queue.sent(.name)?.displayName, "B")

        queue.enqueue(.displayName("D", userID: userID))
        XCTAssertEqual(queue.changes.map(\.displayName), ["B", "D"])
    }

    func testPhotoUploadAndRemovalReplaceEachOther() {
        var queue = ProfileChangeQueue()
        queue.enqueue(.avatarUpload(Data([1]), contentType: "image/jpeg", userID: userID))
        queue.enqueue(.avatarDelete(userID: userID))
        XCTAssertEqual(queue.changes.map(\.kind), [.avatarDelete])
    }

    func testSentChangeGoesFirstThenNameBeforePhoto() {
        var queue = ProfileChangeQueue()
        queue.enqueue(.avatarUpload(Data([1]), contentType: "image/jpeg", userID: userID))
        queue.enqueue(.displayName("A", userID: userID))
        XCTAssertEqual(queue.next?.kind, .displayName)

        let photo = queue.changes[0].requestID
        queue.markSent(photo, baseRevision: 2)
        XCTAssertEqual(queue.next?.requestID, photo)
    }

    func testMarkSentKeepsTheFirstBaseRevision() {
        var queue = ProfileChangeQueue()
        queue.enqueue(.displayName("A", userID: userID))
        let id = queue.changes[0].requestID
        XCTAssertNil(queue.changes[0].baseRevision)
        queue.markSent(id, baseRevision: 3)
        queue.markSent(id, baseRevision: 9)
        XCTAssertEqual(queue.changes[0].baseRevision, 3)
        XCTAssertTrue(queue.changes[0].hasBeenSent)
    }

    func testEarlierSingleChangeRecordDecodesAsSent() throws {
        let legacy = """
        {"kind":"displayName","requestID":"11111111-1111-4111-8111-111111111111",
         "userID":"\(userID)","baseRevision":5,"displayName":"A"}
        """
        let change = try JSONDecoder().decode(
            PendingProfileChange.self,
            from: Data(legacy.utf8)
        )
        XCTAssertTrue(change.hasBeenSent)
        XCTAssertEqual(change.baseRevision, 5)
    }
}

final class ProfileNameRulesTests: XCTestCase {
    func testNameIsTrimmedAndCountedInUnicodeScalars() {
        XCTAssertEqual(ProfileNameRules.validate("  Mika \n"), .valid("Mika"))
        XCTAssertEqual(ProfileNameRules.validate("   "), .empty)
        XCTAssertEqual(ProfileNameRules.validate(String(repeating: "あ", count: 80)), .valid(String(repeating: "あ", count: 80)))
        XCTAssertEqual(ProfileNameRules.validate(String(repeating: "あ", count: 81)), .tooLong)
    }

    func testCounterAppearsAboveSixtyCharacters() {
        XCTAssertFalse(ProfileNameRules.showsCounter(String(repeating: "a", count: 60)))
        XCTAssertTrue(ProfileNameRules.showsCounter(String(repeating: "a", count: 61)))
    }
}
