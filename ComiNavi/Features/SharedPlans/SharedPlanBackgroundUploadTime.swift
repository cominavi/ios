import UIKit

/// Background time for Shared Plan edits that the server does not have yet.
///
/// iOS suspends the app a few seconds after the phone is locked. An edit
/// made just before that is safe on disk, but the friends see it only when
/// the app is open again. While this object holds a background task, iOS
/// lets the app run for about 30 s more, so the sync session can send the
/// edit and get its acknowledgement.
///
/// The task starts when the app goes to the background with an unsent edit
/// on a session that can send it. It ends when the edits are acknowledged,
/// when iOS says that the time is over, or when the app is active again.
@MainActor
final class SharedPlanBackgroundUploadTime {
    /// The two calls into UIKit, so a test can stand in for iOS.
    @MainActor
    struct System {
        /// Starts a background task. iOS calls `expired` shortly before the
        /// time ends. Returns nil when iOS grants no time.
        var begin: @MainActor (
            _ expired: @escaping @MainActor @Sendable () -> Void
        ) -> UIBackgroundTaskIdentifier?
        var end: @MainActor (UIBackgroundTaskIdentifier) -> Void

        static let application = System(
            begin: { expired in
                let task = UIApplication.shared.beginBackgroundTask(
                    withName: "shared-plan-sync",
                    expirationHandler: expired
                )
                return task == .invalid ? nil : task
            },
            end: { UIApplication.shared.endBackgroundTask($0) }
        )
    }

    private let system: System
    private var task: UIBackgroundTaskIdentifier?
    /// Marks the expiry handler of the current task. The handler of a task
    /// that has ended is ignored.
    private var taskGeneration: UInt64 = 0
    private var isInBackground = false
    /// iOS ended the time of this stay in the background. It grants no more
    /// before the app is active again.
    private var timeExpired = false
    /// Called after iOS ended the time and the task was given back.
    var onExpiry: (@MainActor () -> Void)?

    init(system: System = .application) {
        self.system = system
    }

    var isHoldingTime: Bool { task != nil }

    /// Call it one time for each stay in the background.
    func sceneEnteredBackground(hasUnsentEdits: Bool) {
        isInBackground = true
        timeExpired = false
        update(hasUnsentEdits: hasUnsentEdits)
    }

    func sceneBecameActive() {
        isInBackground = false
        timeExpired = false
        endTask()
    }

    /// The store calls this each time a sync status or the set of unsent
    /// edits changes.
    func update(hasUnsentEdits: Bool) {
        guard isInBackground, hasUnsentEdits, !timeExpired else {
            endTask()
            return
        }
        guard task == nil else { return }
        let generation = taskGeneration
        let begun = system.begin { [weak self] in self?.expire(generation) }
        guard let begun else { return }
        // With no time left iOS can call the handler before `begin` returns.
        if timeExpired {
            system.end(begun)
        } else {
            task = begun
        }
    }

    private func expire(_ generation: UInt64) {
        guard generation == taskGeneration else { return }
        timeExpired = true
        endTask()
        onExpiry?()
    }

    private func endTask() {
        taskGeneration &+= 1
        guard let task else { return }
        self.task = nil
        system.end(task)
    }
}
