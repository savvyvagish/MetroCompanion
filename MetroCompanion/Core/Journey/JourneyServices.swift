//
//  JourneyServices.swift
//  MetroCompanion
//

import Foundation

// MARK: - Location

nonisolated enum LocationAuthorization: Hashable, Sendable {
    case notDetermined
    case denied
    /// Blocked by parental controls or device management; the user can't change it.
    case restricted
    /// `precise` is false when the user turned off Precise Location (fixes are kilometres wide).
    case authorized(precise: Bool)
    case unavailable
}

nonisolated enum LocationServiceEvent: Hashable, Sendable {
    case authorizationChanged(LocationAuthorization)
    /// Core Location couldn't get a fix right now (e.g. underground). Not an error to surface loudly.
    case fixTemporarilyUnavailable
}

/// Supplies position samples while automatic tracking is on.
/// Permission is requested only inside `start(allowBackground:)`, i.e. when the rider opts in.
protocol LocationTrackingService: AnyObject {
    var authorization: LocationAuthorization { get }
    /// Requests When-In-Use permission if needed, then starts delivering samples.
    /// `allowBackground` keeps updates running while the phone is locked.
    func start(allowBackground: Bool) async -> LocationAuthorization
    func setAllowsBackground(_ allowed: Bool)
    func stop()
    var onSample: ((LocationSample) -> Void)? { get set }
    var onEvent: ((LocationServiceEvent) -> Void)? { get set }
}

final class UnavailableLocationTrackingService: LocationTrackingService {
    var authorization: LocationAuthorization { .unavailable }
    var onSample: ((LocationSample) -> Void)?
    var onEvent: ((LocationServiceEvent) -> Void)?
    func start(allowBackground: Bool) async -> LocationAuthorization { .unavailable }
    func setAllowsBackground(_ allowed: Bool) {}
    func stop() {}
}

// MARK: - Notifications

nonisolated enum JourneyNotificationKind: String, Hashable, Sendable {
    case upcomingInterchange
    case upcomingDestination
}

/// Schedules local notifications for journey milestones. Permission is
/// requested only inside `requestAuthorization()`, when the rider opts in.
protocol JourneyNotificationService: AnyObject {
    func requestAuthorization() async -> Bool
    /// Delivers a notification now. `identifier` makes repeats replace rather than duplicate.
    func notify(identifier: String, title: String, body: String) async
    func cancelAll(journeyID: String) async
}

final class NoopJourneyNotificationService: JourneyNotificationService {
    func requestAuthorization() async -> Bool { false }
    func notify(identifier: String, title: String, body: String) async {}
    func cancelAll(journeyID: String) async {}
}

// MARK: - Preferences

/// The rider's opt-in choices. Off by default; nothing asks for permission until these are turned on.
protocol JourneyPreferencesStore: AnyObject {
    var locationDetectionEnabled: Bool { get set }
    var backgroundTrackingEnabled: Bool { get set }
    var notificationsEnabled: Bool { get set }
}

final class UserDefaultsJourneyPreferences: JourneyPreferencesStore {
    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    var locationDetectionEnabled: Bool {
        get { defaults.bool(forKey: "journey.locationDetection") }
        set { defaults.set(newValue, forKey: "journey.locationDetection") }
    }
    var backgroundTrackingEnabled: Bool {
        get { defaults.bool(forKey: "journey.backgroundTracking") }
        set { defaults.set(newValue, forKey: "journey.backgroundTracking") }
    }
    var notificationsEnabled: Bool {
        get { defaults.bool(forKey: "journey.notifications") }
        set { defaults.set(newValue, forKey: "journey.notifications") }
    }
}

final class InMemoryJourneyPreferences: JourneyPreferencesStore {
    var locationDetectionEnabled = false
    var backgroundTrackingEnabled = false
    var notificationsEnabled = false
}
