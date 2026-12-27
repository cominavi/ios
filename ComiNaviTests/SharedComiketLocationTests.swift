import Foundation
import XCTest

@testable import ComiNavi

@MainActor
final class SharedComiketLocationTests: XCTestCase {
  func testLinkRoundTripUsesStableCatalogIdentifiersAndSide() throws {
    let location = try XCTUnwrap(
      SharedComiketLocation(
        eventNumber: 108,
        sceneID: .init(day: 2, mapID: 4),
        tableID: .init(blockID: 37, spaceNumber: 16),
        subspace: 1
      ))

    XCTAssertEqual(
      location.url.absoluteString,
      "cominavi://p/AWwCBCUQAg"
    )
    XCTAssertLessThan(location.url.absoluteString.count, 30)
    XCTAssertEqual(SharedComiketLocation(url: location.url), location)
    XCTAssertEqual(
      location.clipboardText(locationText: "2日目 西ホール ま16b付近"),
      "2日目 西ホール ま16b付近\ncominavi://p/AWwCBCUQAg"
    )
  }

  func testLegacyQueryLinkRemainsReadable() throws {
    let url = try XCTUnwrap(
      URL(
        string: "cominavi://place?v=1&event=108&day=1&map=2&block_id=10&space=7"
      ))

    let location = try XCTUnwrap(SharedComiketLocation(url: url))
    // A link without a side must not invent one.
    XCTAssertNil(location.subspace)
    XCTAssertEqual(location.url.absoluteString, "cominavi://p/AWwBAgoHAA")
  }

  func testParserRejectsDuplicateFieldsUnknownVersionAndInvalidRanges() {
    XCTAssertNil(
      parse(
        "cominavi://place?v=1&event=108&day=1&day=2&map=2&block_id=10&space=7"
      ))
    XCTAssertNil(
      parse(
        "cominavi://place?v=2&event=108&day=1&map=2&block_id=10&space=7"
      ))
    XCTAssertNil(
      parse(
        "cominavi://place?v=1&event=108&day=0&map=2&block_id=10&space=7"
      ))
    XCTAssertNil(
      parse(
        "cominavi://place?v=1&event=108&day=1&map=2&block_id=10&space=7&side=c"
      ))
  }

  func testOAuthCallbackIsNotTreatedAsALocationLink() throws {
    let oauthURL = try XCTUnwrap(URL(string: "cominavi://oauth/circlems/landing?code=secret"))

    XCTAssertFalse(SharedComiketLocation.isLocationURL(oauthURL))
    XCTAssertNil(SharedComiketLocation(url: oauthURL))
  }

  func testClipboardTextFindsAnEmbeddedLink() throws {
    let text =
      "2日目 西ホール ま16a\n<cominavi://place?v=1&event=108&day=2&map=4&block_id=37&space=16&side=a>"

    let location = try XCTUnwrap(SharedComiketLocation.first(in: text))

    XCTAssertEqual(location.eventNumber, 108)
    XCTAssertEqual(location.sceneID, .init(day: 2, mapID: 4))
    XCTAssertEqual(location.tableID, .init(blockID: 37, spaceNumber: 16))
    XCTAssertEqual(location.subspace, 0)
  }

  func testInboxAcknowledgesOnlyTheCurrentRequest() throws {
    let inbox = SharedLocationInbox()
    let url = try XCTUnwrap(
      URL(
        string: "cominavi://place?v=1&event=108&day=2&map=4&block_id=37&space=16"
      ))

    XCTAssertTrue(inbox.receive(url: url))
    let request = try XCTUnwrap(inbox.pending)
    inbox.acknowledge(UUID())
    XCTAssertEqual(inbox.pending, request)
    inbox.acknowledge(request.id)
    XCTAssertNil(inbox.pending)
  }

  func testAutomaticClipboardImporterReadsEachChangeOnlyOnceAndIgnoresOtherText() async throws {
    let suiteName = "SharedComiketLocationTests.\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let pasteboard = TestPasteboard(
      changeCount: 9,
      string: "cominavi://place?v=1&event=108&day=2&map=4&block_id=37&space=16"
    )
    let importer = SharedLocationClipboardImporter(
      pasteboard: pasteboard,
      defaults: defaults
    )
    let inbox = SharedLocationInbox()

    let firstImported = await importer.importIfChanged(into: inbox)
    XCTAssertTrue(firstImported)
    let request = try XCTUnwrap(inbox.pending)
    inbox.acknowledge(request.id)
    let repeatedImported = await importer.importIfChanged(into: inbox)
    XCTAssertFalse(repeatedImported)
    XCTAssertEqual(pasteboard.stringReadCount, 1)

    pasteboard.changeCount = 10
    pasteboard.string = "ordinary clipboard text"
    let ordinaryImported = await importer.importIfChanged(into: inbox)
    XCTAssertFalse(ordinaryImported)
    XCTAssertNil(inbox.pending)
    XCTAssertNil(inbox.issue)
    XCTAssertEqual(pasteboard.stringReadCount, 2)

    pasteboard.changeCount = 11
    pasteboard.string = nil
    let emptyImported = await importer.importIfChanged(into: inbox)
    XCTAssertFalse(emptyImported)
    XCTAssertNil(inbox.pending)
    XCTAssertEqual(pasteboard.stringReadCount, 2)
  }

  func testAutomaticClipboardImporterDropsStaleReadWhenCancelled() async throws {
    let suiteName = "SharedComiketLocationTests.\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let pasteboard = TestPasteboard(
      changeCount: 1,
      string: "cominavi://place?v=1&event=108&day=2&map=4&block_id=37&space=16"
    )
    let readStarted = expectation(description: "clipboard read started")
    var resumeRead: CheckedContinuation<Void, Never>?
    pasteboard.beforeRead = {
      readStarted.fulfill()
      await withCheckedContinuation { continuation in
        resumeRead = continuation
      }
    }
    let importer = SharedLocationClipboardImporter(
      pasteboard: pasteboard,
      defaults: defaults
    )
    let inbox = SharedLocationInbox()

    let importTask = Task {
      await importer.importIfChanged(into: inbox)
    }
    await fulfillment(of: [readStarted], timeout: 1.0)
    importer.cancelPendingImport()
    resumeRead?.resume()
    let imported = await importTask.value

    XCTAssertFalse(imported)
    XCTAssertNil(inbox.pending)
    XCTAssertEqual(pasteboard.stringReadCount, 1)
  }

  func testAutomaticClipboardImporterSupersedesStaleInFlightReadWhenChangeCountAdvances() async throws {
    let suiteName = "SharedComiketLocationTests.\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let pasteboard = TestPasteboard(
      changeCount: 1,
      string: "cominavi://place?v=1&event=108&day=2&map=4&block_id=37&space=16"
    )
    let firstReadStarted = expectation(description: "first clipboard read started")
    var resumeFirstRead: CheckedContinuation<Void, Never>?
    pasteboard.beforeRead = {
      firstReadStarted.fulfill()
      await withCheckedContinuation { continuation in
        resumeFirstRead = continuation
      }
    }
    let importer = SharedLocationClipboardImporter(
      pasteboard: pasteboard,
      defaults: defaults
    )
    let inbox = SharedLocationInbox()

    let firstTask = Task {
      await importer.importIfChanged(into: inbox)
    }
    await fulfillment(of: [firstReadStarted], timeout: 1.0)

    pasteboard.beforeRead = nil
    pasteboard.changeCount = 2
    pasteboard.string = "cominavi://place?v=1&event=108&day=1&map=4&block_id=37&space=15"
    let secondImported = await importer.importIfChanged(into: inbox)
    XCTAssertTrue(secondImported)
    XCTAssertEqual(inbox.pending?.location.sceneID.day, 1)

    resumeFirstRead?.resume()
    let firstImported = await firstTask.value
    XCTAssertFalse(firstImported)
    XCTAssertEqual(inbox.pending?.location.sceneID.day, 1)
  }

  func testAutomaticClipboardImporterDropsResultWhenPasteboardChangesMidRead() async throws {
    let suiteName = "SharedComiketLocationTests.\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let pasteboard = TestPasteboard(
      changeCount: 1,
      string: "cominavi://place?v=1&event=108&day=2&map=4&block_id=37&space=16"
    )
    pasteboard.beforeRead = {
      pasteboard.changeCount = 2
    }
    let importer = SharedLocationClipboardImporter(
      pasteboard: pasteboard,
      defaults: defaults
    )
    let inbox = SharedLocationInbox()

    let imported = await importer.importIfChanged(into: inbox)
    XCTAssertFalse(imported)
    XCTAssertNil(inbox.pending)
    XCTAssertEqual(pasteboard.stringReadCount, 1)
  }

  private func parse(_ value: String) -> SharedComiketLocation? {
    URL(string: value).flatMap(SharedComiketLocation.init(url:))
  }
}

@MainActor
private final class TestPasteboard: SharedLocationPasteboard {
  var changeCount: Int
  var string: String?
  var beforeRead: (@MainActor () async -> Void)?
  private(set) var stringReadCount = 0

  init(changeCount: Int, string: String?) {
    self.changeCount = changeCount
    self.string = string
  }

  func readStringIfHasStrings() async -> String? {
    if let beforeRead {
      await beforeRead()
    }
    guard let string else { return nil }
    stringReadCount += 1
    return string
  }
}
