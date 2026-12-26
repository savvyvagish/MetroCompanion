//
//  CoreLocationTrackingService.swift
//  MetroCompanion
//

#if os(iOS)
import CoreLocation
import Foundation

/// Location updates for automatic station detection.
///
/// Battery and privacy choices:
/// - ~100 m accuracy (Wi-Fi/cell assisted) rather than best-for-navigation GPS:
///   stations are ~1.2 km apart and the arrival radius is 200 m;
/// - a 50 m distance filter, so a phone sitting on a platform produces no updates;
/// - When-In-Use permission only. Background tracking uses the `location`
///   background mode with updates started in the foreground, which iOS allows
///   without Always permission and marks with the location indicator;
/// - automatic pausing is off, because iOS doesn't resume paused updates in
///   the background and a long platform wait would end tracking;
/// - samples go straight to the detector; nothing is stored or sent anywhere.
final class CoreLocationTrackingService: LocationTrackingService {
    var onSample: ((LocationSample) -> Void)?
    var onEvent: ((LocationServiceEvent) -> Void)?

    private let manager = CLLocationManager()
    private let delegate = LocationDelegate()
    private var authorizationWaiters: [CheckedContinuation<Void, Never>] = []

    init() {
        manager.delegate = delegate
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.distanceFilter = 50
        manager.activityType = .otherNavigation
        manager.pausesLocationUpdatesAutomatically = false

        delegate.onAuthorizationChange = { [weak self] in self?.authorizationDidChange() }
        delegate.onSamples = { [weak self] samples in
            guard let self else { return }
            samples.forEach { self.onSample?($0) }
        }
        delegate.onError = { [weak self] code in
            guard let self else { return }
            if code == .denied {
                self.stop()
                self.onEvent?(.authorizationChanged(self.authorization))
            } else {
                // .locationUnknown and similar: no fix right now; keep listening.
                self.onEvent?(.fixTemporarilyUnavailable)
            }
        }
    }

    var authorization: LocationAuthorization {
        switch manager.authorizationStatus {
        case .notDetermined: .notDetermined
        case .denied: .denied
        case .restricted: .restricted
        case .authorizedAlways, .authorizedWhenInUse: .authorized(precise: manager.accuracyAuthorization == .fullAccuracy)
        @unknown default: .denied
        }
    }

    func start(allowBackground: Bool) async -> LocationAuthorization {
        if manager.authorizationStatus == .notDetermined {
            await withCheckedContinuation { continuation in
                authorizationWaiters.append(continuation)
                manager.requestWhenInUseAuthorization()
            }
        }
        // Reduced (imprecise) accuracy gives kilometre-wide fixes: useless for stations, so don't run.
        guard case .authorized(precise: true) = authorization else { return authorization }
        setAllowsBackground(allowBackground)
        manager.startUpdatingLocation()
        return authorization
    }

    /// Whether Info.plist declares the `location` background mode. Setting
    /// `allowsBackgroundLocationUpdates` without it raises an exception.
    static let backgroundModeDeclared: Bool = {
        (Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String])?.contains("location") ?? false
    }()

    func setAllowsBackground(_ allowed: Bool) {
        let allowed = allowed && Self.backgroundModeDeclared
        manager.allowsBackgroundLocationUpdates = allowed
        manager.showsBackgroundLocationIndicator = allowed
    }

    func stop() {
        manager.stopUpdatingLocation()
        if Self.backgroundModeDeclared { manager.allowsBackgroundLocationUpdates = false }
    }

    private func authorizationDidChange() {
        // The delegate also reports the initial status on creation; only a decision resolves waiters.
        if manager.authorizationStatus != .notDetermined {
            authorizationWaiters.forEach { $0.resume() }
            authorizationWaiters.removeAll()
        }
        onEvent?(.authorizationChanged(authorization))
    }
}

/// Bridges `CLLocationManagerDelegate` callbacks (delivered on the main thread,
/// where the manager was created) to closures.
private final class LocationDelegate: NSObject, CLLocationManagerDelegate {
    var onAuthorizationChange: (() -> Void)?
    var onSamples: (([LocationSample]) -> Void)?
    var onError: ((CLError.Code?) -> Void)?

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated { onAuthorizationChange?() }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let samples = locations.map {
            LocationSample(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude,
                           accuracy: $0.horizontalAccuracy, timestamp: $0.timestamp)
        }
        MainActor.assumeIsolated { onSamples?(samples) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        let code = (error as? CLError)?.code
        MainActor.assumeIsolated { onError?(code) }
    }
}
#endif
