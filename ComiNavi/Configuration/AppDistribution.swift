import Foundation
import StoreKit

/// Where this installation of the app came from, as StoreKit reports it.
///
/// The TestFlight build configuration produces one binary that goes both to
/// TestFlight testers and, once promoted, to the App Store, so the build
/// configuration cannot tell the two apart. StoreKit's app transaction can:
/// its environment is `.sandbox` for a TestFlight install, `.production` for
/// an App Store install, and `.xcode` for an app that Xcode installed.
enum AppDistributionChannel: String, Sendable, CaseIterable {
    case appStore
    case testFlight
    case xcode

    init?(_ environment: AppStore.Environment) {
        switch environment {
        case .production: self = .appStore
        case .sandbox: self = .testFlight
        case .xcode: self = .xcode
        default: return nil
        }
    }
}

/// The channel of this installation, resolved from `AppTransaction` once per
/// launch and remembered for the next launch, so code that runs before the
/// app transaction arrives (the map, created at launch) can read it
/// synchronously.
///
/// The remembered channel belongs to one installation. iOS puts each
/// installed or updated bundle in a new container, so an App Store install
/// over a TestFlight one never reads the TestFlight answer: it reads nothing
/// until its own app transaction arrives.
enum AppDistribution {
    static let defaultsKey = "cominavi.appDistribution"

    /// The remembered channel of this installation, or nil before its first
    /// app transaction arrives or when StoreKit could not verify it.
    static var current: AppDistributionChannel? {
        channel(defaults: .standard, installation: installationID)
    }

    /// The remembered channel as it was when the app launched. The map's
    /// mode follows this one, so a channel that StoreKit reports later in
    /// the launch (the first launch after an install or update) cannot
    /// change the map halfway through a launch.
    static let atLaunch: AppDistributionChannel? = current

    static func channel(defaults: UserDefaults, installation: String) -> AppDistributionChannel? {
        guard let record = defaults.dictionary(forKey: defaultsKey),
              record["installation"] as? String == installation,
              let raw = record["channel"] as? String
        else { return nil }
        return AppDistributionChannel(rawValue: raw)
    }

    static func remember(_ channel: AppDistributionChannel?, defaults: UserDefaults, installation: String) {
        guard let channel else {
            defaults.removeObject(forKey: defaultsKey)
            return
        }
        defaults.set(["installation": installation, "channel": channel.rawValue], forKey: defaultsKey)
    }

    /// The bundle's container directory, which changes with each install and
    /// each update.
    static var installationID: String {
        Bundle.main.bundleURL.deletingLastPathComponent().lastPathComponent
    }

    @MainActor private static var resolution: Task<AppDistributionChannel?, Never>?

    /// Asks StoreKit for this installation's channel once per launch and
    /// remembers it. Only a verified app transaction counts: an unverified
    /// one forgets the channel, and an unknown channel is treated as the App
    /// Store by every caller.
    @MainActor @discardableResult
    static func resolve() async -> AppDistributionChannel? {
        if let resolution { return await resolution.value }
        let task = Task { @MainActor () -> AppDistributionChannel? in
            let result: VerificationResult<AppTransaction>
            do {
                result = try await AppTransaction.shared
            } catch {
                // Offline or StoreKit unavailable: keep what this
                // installation remembered from an earlier launch.
                return current
            }
            let channel: AppDistributionChannel?
            switch result {
            case .verified(let transaction):
                channel = AppDistributionChannel(transaction.environment)
            case .unverified:
                channel = nil
            }
            remember(channel, defaults: .standard, installation: installationID)
            return channel
        }
        resolution = task
        return await task.value
    }
}
