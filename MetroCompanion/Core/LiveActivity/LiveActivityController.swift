//
//  LiveActivityController.swift
//  MetroCompanion
//

import Foundation

/// What the app knows about the journey's Live Activity.
enum LiveActivityStatus: Equatable {
    /// No journey, so no activity expected.
    case idle
    case running
    /// The journey finished; the activity shows its final state until the system removes it.
    case completed
    /// The user has turned off Live Activities for this app (or system-wide).
    case disabled
    /// A journey is active but its Live Activity was ended or dismissed outside the app.
    case notRunning
    /// The platform doesn't support Live Activities (e.g. macOS, visionOS).
    case unsupported
    case failed(String)
}

enum LiveActivityError: Error, Equatable {
    case disabled
    case unsupported
    case requestFailed(String)
}

/// How an ended activity leaves the Lock Screen.
enum LiveActivityDismissal: Equatable {
    /// Remove straight away (cancelled, replaced, or dismissed by the user in-app).
    case immediate
    /// Keep the final "arrived" state visible for a while, then let the system remove it.
    case afterCompletion
}

/// Abstraction over ActivityKit so journey logic can be tested without it.
protocol LiveActivityController: AnyObject {
    var areActivitiesEnabled: Bool { get }
    /// Called when the activity ends or is dismissed outside the app.
    var onActivityEndedExternally: (() -> Void)? { get set }

    func start(for journey: JourneyProgress, tracking: LiveTrackingIndicator?) async throws(LiveActivityError)
    /// Pushes the journey's current state. Implementations skip updates whose content is unchanged.
    func update(for journey: JourneyProgress, tracking: LiveTrackingIndicator?) async
    func end(for journey: JourneyProgress?, dismissal: LiveActivityDismissal) async
    /// Reattaches to a running activity for `journey`, ending any stale or orphaned ones.
    /// Returns `true` if an activity for `journey` is running afterwards.
    func reconcile(with journey: JourneyProgress?) async -> Bool
}

/// Used on platforms without ActivityKit.
final class UnsupportedLiveActivityController: LiveActivityController {
    var areActivitiesEnabled: Bool { false }
    var onActivityEndedExternally: (() -> Void)?

    func start(for journey: JourneyProgress, tracking: LiveTrackingIndicator?) async throws(LiveActivityError) { throw .unsupported }
    func update(for journey: JourneyProgress, tracking: LiveTrackingIndicator?) async {}
    func end(for journey: JourneyProgress?, dismissal: LiveActivityDismissal) async {}
    func reconcile(with journey: JourneyProgress?) async -> Bool { false }
}
