@testable import ComiNavi
import XCTest

/// Saving a circle's notes (design §5.4, §9.8).
@MainActor
final class SharedPlanNotesModelTests: XCTestCase {
    private static let circle = SharedPlanCircleKey(comiketNo: 104, wcID: 19_016_572)!
    private let replicaID = UUID()

    func testTypingDuringASaveContinuesFromTheSavedText() async {
        let saving = NotesSavingStub()
        saving.suspendNextCommit = true
        let model = makeModel(saving, shown: "集合9時")

        model.edit("集合10時")
        let firstSave = Task { await model.commit() }
        await saving.waitUntilCommitIsSuspended()
        model.edit("集合10時、東7")
        saving.releaseCommit()
        await firstSave.value
        await model.commit()

        // The second save starts from the first one's text, so the first
        // change is not merged in a second time.
        XCTAssertEqual(saving.committed.map(\.baseText), ["集合9時", "集合10時"])
        XCTAssertEqual(saving.committed.last?.text, "集合10時、東7")
        XCTAssertFalse(model.hasUnsavedText)
    }

    func testNextEditUsesMergedTextIncludingPeerLine() async {
        let saving = NotesSavingStub()
        var shown = "9am"
        let model = SharedPlanNotesModel(
            planID: "plan", circle: Self.circle, service: saving,
            replicaID: { self.replicaID }, shownText: { shown }
        )
        model.edit("10am")
        await model.commit()
        shown = "10am\nEast"
        model.planShows(shown)
        model.edit(shown + "!")
        await model.commit()
        XCTAssertEqual(saving.committed.last?.baseText, shown)
    }

    func testEveryEditIsKeptOnTheDeviceBeforeItIsSaved() async {
        let saving = NotesSavingStub()
        let model = makeModel(saving, shown: "")

        model.edit("東7")
        model.edit("東7 午前")
        await model.commit()

        XCTAssertEqual(saving.persisted.map(\.text), ["東7", "東7 午前"])
        XCTAssertEqual(saving.committed.map(\.text), ["東7 午前"])
    }

    func testAFailedSaveKeepsTheTextToRecover() async {
        let saving = NotesSavingStub()
        saving.commitError = SharedPlanError.syncProtocolViolation
        let model = makeModel(saving, shown: "集合9時")

        model.edit("集合10時")
        await model.commit()

        XCTAssertTrue(model.hasUnsavedText)
        XCTAssertEqual(model.text, "集合10時")
        XCTAssertEqual(model.draft?.reason, .mutationFailed)
        XCTAssertNotNil(model.failure)
    }

    func testEditingBackToTheShownTextStagesNothing() async {
        let saving = NotesSavingStub()
        let model = makeModel(saving, shown: "集合9時")

        model.edit("集合9時")
        await model.commit()

        XCTAssertTrue(saving.persisted.isEmpty)
        XCTAssertTrue(saving.committed.isEmpty)
    }

    private func makeModel(_ saving: NotesSavingStub, shown: String) -> SharedPlanNotesModel {
        let replicaID = replicaID
        return SharedPlanNotesModel(
            planID: "plan",
            circle: Self.circle,
            service: saving,
            replicaID: { replicaID },
            shownText: { shown },
            // Saves happen only when a test commits.
            idleDelay: .seconds(3_600)
        )
    }
}

@MainActor
private final class NotesSavingStub: SharedPlanNotesSaving {
    private(set) var persisted: [SharedPlanMemoDraft] = []
    private(set) var committed: [SharedPlanMemoDraft] = []
    var suspendNextCommit = false
    var commitError: Error?
    private var suspended: CheckedContinuation<Void, Never>?
    private var suspensionWaiters: [CheckedContinuation<Void, Never>] = []

    func persistMemoDraft(_ draft: SharedPlanMemoDraft) async throws {
        persisted.append(draft)
    }

    func commitMemoDraft(_ draft: SharedPlanMemoDraft, now: Date) async throws -> Bool {
        if let commitError { throw commitError }
        committed.append(draft)
        if suspendNextCommit {
            suspendNextCommit = false
            await withCheckedContinuation { continuation in
                suspended = continuation
                suspensionWaiters.forEach { $0.resume() }
                suspensionWaiters = []
            }
        }
        return true
    }

    func waitUntilCommitIsSuspended() async {
        guard suspended == nil else { return }
        await withCheckedContinuation { suspensionWaiters.append($0) }
    }

    func releaseCommit() {
        suspended?.resume()
        suspended = nil
    }
}
