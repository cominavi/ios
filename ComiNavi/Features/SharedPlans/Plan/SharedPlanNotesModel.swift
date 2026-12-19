import Foundation

/// Where a circle's notes are saved: the store, or a stub in tests.
@MainActor
protocol SharedPlanNotesSaving: AnyObject {
    /// Keeps the draft on this device, so nothing typed is lost.
    func persistMemoDraft(_ draft: SharedPlanMemoDraft) async throws
    /// Writes the draft's change into the plan, merged with what friends
    /// wrote since its base. Returns whether the note changed.
    func commitMemoDraft(_ draft: SharedPlanMemoDraft, now: Date) async throws -> Bool
}

extension SharedPlanStore: SharedPlanNotesSaving {}

/// Saving one circle's notes (design §5.4, §9.8). Each edit is kept on the
/// device at once and written into the plan after 5 seconds without typing,
/// when the field loses focus, when you leave the screen and when the app
/// goes to the background; never while the keyboard is composing (marked
/// text). Typing that goes on while a save is in flight continues from the
/// saved text, so the saved change is not merged in twice.
@MainActor
@Observable
final class SharedPlanNotesModel {
    let planID: String
    let circle: SharedPlanCircleKey

    /// The text being edited, until it is saved.
    private(set) var draft: SharedPlanMemoDraft?
    /// A save has waited 3 seconds or more ("Saving…").
    private(set) var isSlowToSave = false
    private(set) var failure: String?

    @ObservationIgnored private weak var service: (any SharedPlanNotesSaving)?
    @ObservationIgnored private let replicaID: () -> UUID?
    @ObservationIgnored private let shownText: () -> String
    @ObservationIgnored private let idleDelay: Duration
    @ObservationIgnored private var generation: UInt64 = 0
    @ObservationIgnored private var saved: (generation: UInt64, text: String)?
    @ObservationIgnored private var persisting: Task<Void, Never>?
    @ObservationIgnored private var idleTimer: Task<Void, Never>?
    @ObservationIgnored private var saving: Task<Void, Never>?
    /// Whether the keyboard is composing; saving waits until it is not.
    @ObservationIgnored var hasMarkedText: () -> Bool = { false }

    init(
        planID: String,
        circle: SharedPlanCircleKey,
        service: any SharedPlanNotesSaving,
        replicaID: @escaping () -> UUID?,
        shownText: @escaping () -> String,
        restoring restored: SharedPlanMemoDraft? = nil,
        idleDelay: Duration = .seconds(5)
    ) {
        self.planID = planID
        self.circle = circle
        self.service = service
        self.replicaID = replicaID
        self.shownText = shownText
        self.idleDelay = idleDelay
        if let restored, restored.circle == circle {
            draft = restored
            generation = restored.generation
        }
    }

    /// What the field shows: your unsaved text, or the plan's note.
    var text: String { draft?.text ?? shownText() }

    var hasUnsavedText: Bool { draft != nil }

    /// Records an edit and restarts the idle timer.
    func edit(_ text: String, now: Date = Date()) {
        guard text != self.text else { return }
        stage(text, base: base(), now: now)
    }

    /// Saves now: focus loss, leaving the screen, backgrounding.
    func commit(now: Date = Date()) async {
        idleTimer?.cancel()
        idleTimer = nil
        await persisting?.value
        await save(now: now)
    }

    // MARK: Staging

    /// The note this round of editing began from: an unsaved draft keeps
    /// its base; otherwise the text this device saved last, or the note as
    /// shown.
    private func base() -> String? {
        if let saved, draft.map({ $0.generation <= saved.generation }) ?? true {
            return saved.text
        }
        if let draft { return draft.baseText }
        return shownText()
    }

    private func stage(_ text: String, base: String?, now: Date) {
        guard let replicaID = replicaID() else { return }
        generation &+= 1
        let staged = SharedPlanMemoDraft(
            planID: planID,
            replicaID: replicaID,
            circle: circle,
            text: text,
            generation: generation,
            reason: .staged,
            updatedAt: now,
            recoveryMessage: nil,
            baseText: base
        )
        draft = staged
        failure = nil
        idleTimer?.cancel()
        let previous = persisting
        persisting = Task { [weak self] in
            await previous?.value
            guard let self, let service = self.service else { return }
            do {
                try await service.persistMemoDraft(staged)
            } catch {
                self.failure = error.localizedDescription
                return
            }
            guard self.draft?.generation == staged.generation else { return }
            self.scheduleSave()
        }
    }

    private func scheduleSave() {
        idleTimer?.cancel()
        idleTimer = Task { [weak self, idleDelay] in
            try? await Task.sleep(for: idleDelay)
            guard !Task.isCancelled, let self else { return }
            if self.hasMarkedText() {
                self.scheduleSave()
                return
            }
            await self.save(now: Date())
        }
    }

    // MARK: Saving

    private func save(now: Date) async {
        if let saving {
            await saving.value
        }
        guard let draft, let service else { return }
        let task = Task { [weak self] in
            guard let self else { return }
            let slow = Task { [weak self] in
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled else { return }
                self?.isSlowToSave = true
            }
            defer {
                slow.cancel()
                self.isSlowToSave = false
            }
            do {
                let before = self.shownText()
                let changed = try await service.commitMemoDraft(draft, now: now)
                if changed {
                    self.saved = self.shownText() == before ? (draft.generation, draft.text) : nil
                    // Typing that went on during this save began from the
                    // same base; it continues from the saved text instead.
                    if let newer = self.draft,
                       newer.generation > draft.generation,
                       newer.baseText != nil,
                       newer.baseText == draft.baseText
                    {
                        self.stage(newer.text, base: draft.text, now: now)
                    }
                }
                if self.draft?.generation == draft.generation {
                    self.draft = nil
                }
            } catch {
                self.failure = error.localizedDescription
                if self.draft?.generation == draft.generation {
                    self.draft = draft.requiringRecovery(.mutationFailed, message: error.localizedDescription)
                }
            }
        }
        saving = task
        await task.value
        if saving == task { saving = nil }
    }

    /// A published merge can also contain new lines from another member.
    func planShows(_ note: String) {
        if draft == nil {
            self.saved = nil
        }
    }
}
