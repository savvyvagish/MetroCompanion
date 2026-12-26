//
//  ActivityKitLiveActivityController.swift
//  MetroCompanion
//

#if os(iOS)
import ActivityKit
import Foundation
import os

/// Drives the journey Live Activity through ActivityKit. Only local updates
/// are used; there is no push token and no server.
final class ActivityKitLiveActivityController: LiveActivityController {
    typealias JourneyActivity = Activity<MetroJourneyAttributes>

    /// How long a completed journey stays on the Lock Screen before the system removes it.
    static let completedActivityLifetime: TimeInterval = 30 * 60

    var onActivityEndedExternally: (() -> Void)?

    private var activity: JourneyActivity?
    private var lastSentState: MetroJourneyAttributes.ContentState?
    private var stateObservation: Task<Void, Never>?
    private let logger = Logger(subsystem: "MetroCompanion", category: "LiveActivity")

    var areActivitiesEnabled: Bool {
        ActivityAuthorizationInfo().areActivitiesEnabled
    }

    func start(for journey: JourneyProgress, tracking: LiveTrackingIndicator?) async throws(LiveActivityError) {
        guard areActivitiesEnabled else { throw .disabled }

        // Only one journey activity should ever exist.
        await endAll()

        let state = journey.activityState(tracking: tracking)
        do {
            let activity = try JourneyActivity.request(
                attributes: journey.activityAttributes,
                content: ActivityContent(state: state, staleDate: journey.activityStaleDate),
                pushType: nil
            )
            attach(activity)
            lastSentState = state
        } catch {
            logger.error("Live Activity request failed: \(error.localizedDescription, privacy: .public)")
            throw .requestFailed(error.localizedDescription)
        }
    }

    func update(for journey: JourneyProgress, tracking: LiveTrackingIndicator?) async {
        // Updates to an ended or dismissed activity are dropped by the system; the
        // state observer reports those, and the journey carries on in the app.
        guard let activity, activity.activityState == .active else { return }
        let state = journey.activityState(tracking: tracking)
        // ActivityKit rate-limits updates; don't spend budget on no-op refreshes.
        guard state != lastSentState else { return }
        // The stale date lets the system flag times as out of date without waking the app.
        await activity.update(ActivityContent(state: state, staleDate: journey.activityStaleDate))
        lastSentState = state
    }

    func end(for journey: JourneyProgress?, dismissal: LiveActivityDismissal) async {
        let finalContent = journey.map { ActivityContent(state: $0.activityState, staleDate: nil) }
        let policy: ActivityUIDismissalPolicy = switch dismissal {
        case .immediate: .immediate
        case .afterCompletion: .after(Date.now.addingTimeInterval(Self.completedActivityLifetime))
        }
        detach()
        for activity in JourneyActivity.activities {
            await activity.end(finalContent, dismissalPolicy: policy)
        }
    }

    func reconcile(with journey: JourneyProgress?) async -> Bool {
        let running = JourneyActivity.activities.filter { $0.activityState == .active || $0.activityState == .stale }
        let match = journey.flatMap { journey in
            running.first { $0.attributes.journeyID == journey.id.uuidString }
        }

        // End anything that doesn't belong to the persisted journey (orphans or duplicates).
        for activity in JourneyActivity.activities where activity.id != match?.id {
            logger.info("Ending orphaned Live Activity \(activity.id, privacy: .public)")
            await activity.end(nil, dismissalPolicy: .immediate)
        }

        guard let match, let journey else {
            detach()
            return false
        }
        attach(match)
        lastSentState = match.content.state
        // The controller pushes the current state (with its tracking indicator) right after reconciling.
        return true
    }

    // MARK: - Private

    private func attach(_ activity: JourneyActivity) {
        detach()
        self.activity = activity
        stateObservation = Task { [weak self] in
            for await state in activity.activityStateUpdates {
                guard let self, self.activity?.id == activity.id else { return }
                if state == .ended || state == .dismissed {
                    self.detach()
                    self.onActivityEndedExternally?()
                    return
                }
            }
        }
    }

    private func detach() {
        stateObservation?.cancel()
        stateObservation = nil
        activity = nil
        lastSentState = nil
    }

    private func endAll() async {
        detach()
        for activity in JourneyActivity.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }
}
#endif
