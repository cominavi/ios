import CoreLocation
import Observation
import UIKit

@MainActor
@Observable
final class WhereAmILocationService: NSObject {
    private(set) var authorizationStatus: CLAuthorizationStatus
    private(set) var latestReading: WhereAmILocationReading?
    private(set) var headingDegrees: Double?
    private(set) var isUpdatingLocation = false
    private(set) var isUpdatingHeading = false
    private(set) var isLowPowerModeEnabled: Bool

    @ObservationIgnored private var manager: CLLocationManager?
    @ObservationIgnored private let simulated: Bool
    @ObservationIgnored private var wantsLocationUpdates = false
    @ObservationIgnored private var wantsHeadingUpdates = false

    var hasCreatedLocationManager: Bool { manager != nil }

    init(
        locationManager: CLLocationManager? = nil,
        simulatedReading: WhereAmILocationReading? = nil,
        simulatedHeading: Double? = nil,
        simulatedAuthorizationStatus: CLAuthorizationStatus? = nil,
        isLowPowerModeEnabled: Bool = false
    ) {
        simulated =
            simulatedReading != nil || simulatedHeading != nil
            || simulatedAuthorizationStatus != nil
        authorizationStatus =
            simulatedAuthorizationStatus
            ?? (simulated ? .authorizedWhenInUse : .notDetermined)
        latestReading = simulatedReading
        headingDegrees = simulatedHeading
        self.isLowPowerModeEnabled = isLowPowerModeEnabled
        super.init()

        if let locationManager {
            configureManager(locationManager)
        }
    }

    private func configureManager(_ locationManager: CLLocationManager) {
        manager = locationManager
        if !simulated {
            locationManager.delegate = self
        }
        applyPowerPolicy()
        locationManager.activityType = .otherNavigation
        locationManager.pausesLocationUpdatesAutomatically = true
    }

    @discardableResult
    private func ensureManager() -> CLLocationManager {
        if let manager { return manager }
        let created = CLLocationManager()
        configureManager(created)
        return created
    }

    func updatePowerPolicy(isLowPowerModeEnabled: Bool) {
        guard self.isLowPowerModeEnabled != isLowPowerModeEnabled else { return }
        self.isLowPowerModeEnabled = isLowPowerModeEnabled
        applyPowerPolicy()
    }

    func start(
        locationUpdates: Bool,
        headingUpdates: Bool
    ) {
        wantsLocationUpdates = locationUpdates
        wantsHeadingUpdates = headingUpdates

        if simulated {
            isUpdatingLocation =
                locationUpdates
                && (authorizationStatus == .authorizedAlways
                    || authorizationStatus == .authorizedWhenInUse)
            isUpdatingHeading = headingUpdates
            return
        }

        if !locationUpdates && !headingUpdates && manager == nil {
            isUpdatingLocation = false
            isUpdatingHeading = false
            return
        }

        let manager = ensureManager()

        if !locationUpdates {
            stopLocationUpdates()
        } else {
            authorizationStatus = manager.authorizationStatus
            if let cached = manager.location, cached.horizontalAccuracy >= 0 {
                latestReading = Self.reading(from: cached)
            }
        }

        if headingUpdates {
            beginHeadingUpdates()
        } else {
            stopHeadingUpdates()
        }

        if locationUpdates {
            switch authorizationStatus {
            case .notDetermined:
                stopLocationUpdates()
                manager.requestWhenInUseAuthorization()
            case .authorizedAlways, .authorizedWhenInUse:
                beginLocationUpdates()
            case .denied, .restricted:
                stopLocationUpdates()
            @unknown default:
                stopLocationUpdates()
            }
        }
    }

    func stop() {
        wantsLocationUpdates = false
        wantsHeadingUpdates = false
        guard !simulated else {
            isUpdatingLocation = false
            isUpdatingHeading = false
            return
        }
        stopLocationUpdates()
        stopHeadingUpdates()
    }

    private func beginLocationUpdates() {
        guard wantsLocationUpdates, !isUpdatingLocation else { return }
        let manager = ensureManager()
        isUpdatingLocation = true
        manager.startUpdatingLocation()
    }

    private func stopLocationUpdates() {
        manager?.stopUpdatingLocation()
        isUpdatingLocation = false
    }

    private func beginHeadingUpdates() {
        guard wantsHeadingUpdates, CLLocationManager.headingAvailable() else {
            isUpdatingHeading = false
            return
        }
        let manager = ensureManager()
        refreshHeadingOrientation()
        guard !isUpdatingHeading else { return }
        isUpdatingHeading = true
        manager.startUpdatingHeading()
    }

    private func stopHeadingUpdates() {
        manager?.stopUpdatingHeading()
        isUpdatingHeading = false
    }

    private func applyPowerPolicy() {
        guard let manager else { return }
        if isLowPowerModeEnabled {
            manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
            manager.distanceFilter = 25
            manager.headingFilter = 15
        } else {
            manager.desiredAccuracy = kCLLocationAccuracyBest
            manager.distanceFilter = 4
            manager.headingFilter = 2
        }
    }

    private func acceptAuthorization(_ status: CLAuthorizationStatus) {
        authorizationStatus = status
        switch status {
        case .authorizedAlways, .authorizedWhenInUse:
            beginLocationUpdates()
        case .denied, .restricted:
            stopLocationUpdates()
        case .notDetermined:
            stopLocationUpdates()
        @unknown default:
            stopLocationUpdates()
        }
    }

    private func acceptLocation(_ reading: WhereAmILocationReading) {
        guard wantsLocationUpdates, isUpdatingLocation else { return }
        latestReading = reading
    }

    private func acceptHeading(degrees: Double) {
        guard wantsHeadingUpdates, isUpdatingHeading else { return }
        guard !refreshHeadingOrientation() else { return }
        headingDegrees = degrees
    }

    @discardableResult
    private func refreshHeadingOrientation() -> Bool {
        let windowScenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let interfaceOrientation =
            windowScenes.first(where: { $0.activationState == .foregroundActive })?
            .interfaceOrientation
            ?? windowScenes.first(where: { $0.activationState == .foregroundInactive })?
            .interfaceOrientation

        let resolvedOrientation: CLDeviceOrientation?
        if let interfaceOrientation {
            resolvedOrientation = switch interfaceOrientation {
            case .portrait: .portrait
            case .portraitUpsideDown: .portraitUpsideDown
            case .landscapeLeft: .landscapeLeft
            case .landscapeRight: .landscapeRight
            case .unknown: nil
            @unknown default: nil
            }
        } else {
            resolvedOrientation = nil
        }

        let fallbackOrientation: CLDeviceOrientation? = switch UIDevice.current.orientation {
        case .portrait: .portrait
        case .portraitUpsideDown: .portraitUpsideDown
        case .landscapeLeft: .landscapeLeft
        case .landscapeRight: .landscapeRight
        case .unknown, .faceUp, .faceDown: nil
        @unknown default: nil
        }
        guard let manager,
            let orientation = resolvedOrientation ?? fallbackOrientation,
            manager.headingOrientation != orientation
        else { return false }
        manager.headingOrientation = orientation
        return true
    }

    #if DEBUG
        func updateSimulation(
            reading: WhereAmILocationReading? = nil,
            headingDegrees: Double? = nil
        ) {
            guard simulated else { return }
            if let reading, wantsLocationUpdates, isUpdatingLocation {
                latestReading = reading
            }
            if let headingDegrees, wantsHeadingUpdates, isUpdatingHeading {
                self.headingDegrees = headingDegrees
            }
        }
    #endif

    nonisolated private static func reading(from location: CLLocation) -> WhereAmILocationReading {
        WhereAmILocationReading(
            coordinate: GeographicCoordinate(
                latitude: location.coordinate.latitude,
                longitude: location.coordinate.longitude
            ),
            horizontalAccuracy: location.horizontalAccuracy,
            timestamp: location.timestamp
        )
    }
}

extension WhereAmILocationService: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor [weak self] in
            self?.acceptAuthorization(status)
        }
    }

    nonisolated func locationManager(
        _ manager: CLLocationManager,
        didUpdateLocations locations: [CLLocation]
    ) {
        guard let location = locations.last(where: { $0.horizontalAccuracy >= 0 }) else { return }
        let reading = Self.reading(from: location)
        Task { @MainActor [weak self] in
            self?.acceptLocation(reading)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        guard newHeading.headingAccuracy >= 0 else { return }
        let degrees = newHeading.trueHeading >= 0 ? newHeading.trueHeading : newHeading.magneticHeading
        Task { @MainActor [weak self] in
            self?.acceptHeading(degrees: degrees)
        }
    }
}
