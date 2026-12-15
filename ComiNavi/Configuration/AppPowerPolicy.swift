import Foundation
import Observation

@MainActor
protocol AppPowerStateProviding: AnyObject {
    var isLowPowerModeEnabled: Bool { get }
    var thermalState: ProcessInfo.ThermalState { get }
}

extension AppPowerStateProviding {
    var thermalState: ProcessInfo.ThermalState { .nominal }
}

@MainActor
final class ProcessInfoPowerStateSource: AppPowerStateProviding {
    static let shared = ProcessInfoPowerStateSource()

    private init() {}

    var isLowPowerModeEnabled: Bool {
        ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    var thermalState: ProcessInfo.ThermalState {
        ProcessInfo.processInfo.thermalState
    }
}

@MainActor
@Observable
final class AppPowerPolicy: NSObject {
    static let lowPowerMapFramesPerSecond = 30
    /// The map's cap while the iPhone is hot (`.serious`): smooth enough for
    /// a pan, and half the work of a 120 Hz screen. At `.critical` the map
    /// takes the Low Power Mode cap.
    static let hotMapFramesPerSecond = 60

    private(set) var isLowPowerModeEnabled: Bool
    /// The system's thermal state. A hot iPhone throttles the CPU and GPU
    /// whatever the app does; drawing less keeps the frames that remain on
    /// time and lets the iPhone cool.
    private(set) var thermalState: ProcessInfo.ThermalState

    @ObservationIgnored private let source: any AppPowerStateProviding
    @ObservationIgnored private let notificationCenter: NotificationCenter

    init(
        source: any AppPowerStateProviding = ProcessInfoPowerStateSource.shared,
        notificationCenter: NotificationCenter = .default
    ) {
        self.source = source
        self.notificationCenter = notificationCenter
        isLowPowerModeEnabled = source.isLowPowerModeEnabled
        thermalState = source.thermalState
        super.init()

        notificationCenter.addObserver(
            self,
            selector: #selector(powerStateDidChange),
            name: .NSProcessInfoPowerStateDidChange,
            object: nil
        )
        notificationCenter.addObserver(
            self,
            selector: #selector(powerStateDidChange),
            name: ProcessInfo.thermalStateDidChangeNotification,
            object: nil
        )
    }

    deinit {
        notificationCenter.removeObserver(self)
    }

    /// The iPhone is hot enough that the system throttles it.
    var isThermallyConstrained: Bool {
        thermalState == .serious || thermalState == .critical
    }

    /// The map frame-rate cap in Low Power Mode or while the iPhone is hot,
    /// or nil for the screen maximum.
    var mapFrameRateCap: Int? {
        if isLowPowerModeEnabled || thermalState == .critical {
            return Self.lowPowerMapFramesPerSecond
        }
        return thermalState == .serious ? Self.hotMapFramesPerSecond : nil
    }

    func preferredMapFramesPerSecond(maximum: Int) -> Int {
        guard let cap = mapFrameRateCap else { return maximum }
        return min(cap, max(1, maximum))
    }

    /// Only Low Power Mode: a hot iPhone keeps the map's coast and animated
    /// zoom, and draws them at the lower frame rate.
    var suppressesNonessentialAnimation: Bool {
        isLowPowerModeEnabled
    }

    var pausesNonessentialBackdrop: Bool {
        isLowPowerModeEnabled || isThermallyConstrained
    }

    /// The system posts power-state and thermal-state notifications on a
    /// global dispatch queue, so the selector is nonisolated and hops to the
    /// main actor before it reads the source or updates observable state.
    @objc nonisolated private func powerStateDidChange() {
        Task { @MainActor [weak self] in
            self?.refreshPowerState()
        }
    }

    private func refreshPowerState() {
        let isEnabled = source.isLowPowerModeEnabled
        if isEnabled != isLowPowerModeEnabled {
            isLowPowerModeEnabled = isEnabled
        }
        let thermalState = source.thermalState
        if thermalState != self.thermalState {
            self.thermalState = thermalState
        }
    }
}
