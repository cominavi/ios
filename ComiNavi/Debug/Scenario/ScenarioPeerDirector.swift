#if DEBUG
import Foundation

/// Plays a scenario's peer script (`ScenarioSeed.peerPlan(for:)`): friends
/// editing plan A, or Summer Run, after launch.
/// `live` plays a step every few seconds; `step` plays one step per Darwin
/// notification, so an agent can screenshot before and after one remote edit:
///
///     xcrun simctl spawn <udid> notifyutil -p net.cominavi.scenario.step
actor ScenarioPeerDirector {
    static let liveInterval: Duration = .seconds(8)

    private let server: ScenarioSharedPlanServer
    private let script: [ScenarioStep]
    private var nextIndex = 0
    private var liveTask: Task<Void, Never>?

    init(server: ScenarioSharedPlanServer, script: [ScenarioStep] = ScenarioSeed.peerScript) {
        self.server = server
        self.script = script
    }

    var remainingStepCount: Int { script.count - nextIndex }

    func start(mode: AppScenario.PeerMode) {
        switch mode {
        case .off:
            break
        case .live:
            guard liveTask == nil else { return }
            liveTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: Self.liveInterval)
                    guard let self, await self.step() else { return }
                }
            }
        case .step:
            ScenarioStepSignal.observe()
        }
    }

    /// Plays the next scripted edit. Returns false when the script is done.
    @discardableResult
    func step() async -> Bool {
        guard nextIndex < script.count else {
            AppScenario.log.notice("Peer script finished")
            return false
        }
        let index = nextIndex
        nextIndex += 1
        do {
            try await server.applyPeerStep(script[index], index: index)
            AppScenario.log.notice("Peer step \(index + 1) of \(self.script.count) applied")
        } catch {
            AppScenario.log.error(
                "Peer step \(index + 1) failed: \(error.localizedDescription, privacy: .public)"
            )
        }
        return true
    }
}

/// Listens for `net.cominavi.scenario.step` on the Darwin notification
/// center, which `notifyutil -p` inside the simulator posts to.
enum ScenarioStepSignal {
    static func observe() {
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            nil,
            { _, _, _, _, _ in
                Task { await AppScenario.current?.peers.step() }
            },
            AppScenario.stepNotificationName as CFString,
            nil,
            .deliverImmediately
        )
    }
}
#endif
