//
//  JourneyController.swift
//  MetroCompanion
//

import Foundation
import Observation

/// What automatic tracking is doing right now, for the status row and the Live Activity indicator.
enum TrackingStatus: Equatable {
    case off
    case requestingPermission
    case denied
    case restricted
    /// Precise Location is off, so fixes are too coarse to tell stations apart.
    case reducedAccuracy
    case unavailable
    /// Receiving updates (or waiting for them). `estimate` is never a confirmation.
    case active(estimate: ProgressEstimate, background: Bool)

    var liveIndicator: LiveTrackingIndicator? {
        guard case .active(let estimate, _) = self else { return nil }
        if case .signalLost = estimate { return .signalLost }
        return .automatic
    }
}

/// Owns the active journey: starting, confirming arrivals (manual or from
/// location), cancelling, persistence, notifications, and keeping the Live
/// Activity in sync. This is the only place progress changes, and it never
/// changes on a timer.
@Observable
final class JourneyController {
    private(set) var journey: JourneyProgress?
    private(set) var liveActivityStatus: LiveActivityStatus = .idle
    private(set) var tracking: TrackingStatus = .off
    private(set) var notificationsEnabled: Bool
    /// True when notifications were turned on but the system permission was refused.
    private(set) var notificationsDenied = false
    /// The most recent automatic confirmation that skipped stations, for an in-app note.
    private(set) var lastAutomaticSkip: (stopIndex: Int, skipped: Int)?

    let detectorConfiguration: StationArrivalDetector.Configuration

    @ObservationIgnored private let store: any JourneyStore
    @ObservationIgnored private let liveActivities: any LiveActivityController
    @ObservationIgnored private let location: any LocationTrackingService
    @ObservationIgnored private let notifications: any JourneyNotificationService
    @ObservationIgnored private let preferences: any JourneyPreferencesStore
    @ObservationIgnored private let coordinates: () -> [Station.ID: (latitude: Double, longitude: Double)]
    @ObservationIgnored private let clock: () -> Date
    /// Builds a timing plan for (route, from stop index, departure, choice); nil while no data is loaded.
    @ObservationIgnored private let timingProvider: (Route, Int, Date, TimetableChoice) -> JourneyTimingPlan?
    @ObservationIgnored private var detector: StationArrivalDetector?
    @ObservationIgnored private var detectorStatus = StationArrivalDetector.Status()
    @ObservationIgnored private var signalWatchdog: Task<Void, Never>?

    init(
        store: any JourneyStore,
        liveActivities: any LiveActivityController,
        location: any LocationTrackingService = UnavailableLocationTrackingService(),
        notifications: any JourneyNotificationService = NoopJourneyNotificationService(),
        preferences: any JourneyPreferencesStore = InMemoryJourneyPreferences(),
        coordinates: @escaping () -> [Station.ID: (latitude: Double, longitude: Double)] = { [:] },
        detectorConfiguration: StationArrivalDetector.Configuration = .init(),
        clock: @escaping () -> Date = { Date() },
        timingProvider: @escaping (Route, Int, Date, TimetableChoice) -> JourneyTimingPlan? = { _, _, _, _ in nil }
    ) {
        self.timingProvider = timingProvider
        self.store = store
        self.liveActivities = liveActivities
        self.location = location
        self.notifications = notifications
        self.preferences = preferences
        self.coordinates = coordinates
        self.detectorConfiguration = detectorConfiguration
        self.clock = clock
        self.notificationsEnabled = preferences.notificationsEnabled
        liveActivities.onActivityEndedExternally = { [weak self] in
            guard let self, let journey = self.journey, !journey.isOver else { return }
            self.liveActivityStatus = .notRunning
        }
        location.onSample = { [weak self] sample in
            guard let self else { return }
            Task { await self.handle(sample) }
        }
        location.onEvent = { [weak self] event in
            guard let self else { return }
            Task { await self.handle(event) }
        }
    }

    var hasActiveJourney: Bool { journey.map { !$0.isOver } ?? false }
    var automaticTrackingEnabled: Bool { preferences.locationDetectionEnabled }
    var backgroundTrackingEnabled: Bool { preferences.backgroundTrackingEnabled }

    // MARK: Lifecycle

    /// Restores a persisted journey and reconciles it with any running Live Activity.
    func restore() async {
        let persisted = store.load()
        journey = persisted
        let running = await liveActivities.reconcile(with: persisted)
        switch persisted {
        case nil:
            liveActivityStatus = .idle
        case let journey? where journey.isOver:
            liveActivityStatus = .completed
        case _ where running:
            liveActivityStatus = .running
        default:
            liveActivityStatus = statusWhenNotRunning()
        }
        if hasActiveJourney, preferences.locationDetectionEnabled, tracking == .off {
            await startTracking()
        }
        await pushLiveActivity()
    }

    /// Starts a journey on `route`, replacing any existing one. `timing` is the plan the
    /// rider was shown; it's recalculated from now if its first train has already left.
    func start(route: Route, isDemo: Bool, timing: JourneyTimingPlan? = nil) async {
        if journey != nil { await discardJourney() }
        let mode: TrackingMode = preferences.locationDetectionEnabled ? .location : .manual
        let now = clock()
        var plan = timing
        if let shown = timing, let first = shown.firstDeparture, first < now {
            plan = timingProvider(route, 0, now, shown.choice) ?? shown
        }
        let newJourney = JourneyProgress(route: route, isDemo: isDemo, trackingMode: mode, timing: plan)
        journey = newJourney
        store.save(newJourney)
        if preferences.locationDetectionEnabled {
            await startTracking()
        }
        await startLiveActivity(for: newJourney)
    }

    /// Re-requests the Live Activity for the current journey (e.g. after the user dismissed it).
    func restartLiveActivity() async {
        guard let journey, !journey.isOver else { return }
        await startLiveActivity(for: journey)
    }

    /// Abandons an unfinished journey.
    func cancel() async {
        guard let current = journey, !current.isOver else { return }
        await discardJourney()
    }

    /// Clears a completed journey from the app.
    func finish() async {
        guard let current = journey, current.isOver else { return }
        await discardJourney()
    }

    // MARK: Arrivals

    /// The manual "I've reached this station" action. Returns `false` when
    /// nothing changed (duplicate, backwards, or journey over).
    @discardableResult
    func confirmArrivalAtNextStop() async -> Bool {
        guard let journey else { return false }
        return await confirmArrival(atStopIndex: journey.currentStopIndex + 1, source: .manual)
    }

    @discardableResult
    func confirmArrival(atStopIndex stopIndex: Int, source: TrackingMode = .manual) async -> Bool {
        guard var updated = journey else { return false }
        let before = updated
        let now = clock()
        guard updated.confirmArrival(atStopIndex: stopIndex, at: now, source: source) else { return false }
        if source == .manual { lastAutomaticSkip = nil }
        // The confirmed station is the new checkpoint: re-plan the rest from there, at the
        // moment of confirmation, so early or late arrivals get the right next train.
        retime(&updated, anchor: now)
        await apply(updated, previous: before)
        return true
    }

    @discardableResult
    func undoLastArrival() async -> Bool {
        guard var updated = journey else { return false }
        let before = updated
        guard updated.undoLastArrival() else { return false }
        lastAutomaticSkip = nil
        if let previous = updated.arrivals.last {
            retime(&updated, anchor: previous.confirmedAt)
        } else {
            updated.setTiming(updated.initialTiming) // back at the origin: the original plan
        }
        await apply(updated, previous: before)
        return true
    }

    /// Replaces the journey's plan with one from its current stop, leaving at `anchor`.
    /// Keeps the existing plan if no new one can be made (e.g. data not loaded).
    private func retime(_ journey: inout JourneyProgress, anchor: Date) {
        guard let plan = journey.timing, !journey.isOver,
              let updated = timingProvider(journey.route, journey.currentStopIndex, anchor, plan.choice) else { return }
        journey.setTiming(updated)
    }

    /// Confirms the next milestone (the next change, or the destination): "I'm here".
    @discardableResult
    func confirmNextMilestone() async -> Bool {
        guard let journey, let next = journey.timingSnapshot(at: clock())?.next else {
            return await confirmArrivalAtNextStop()
        }
        return await confirmArrival(atStopIndex: next.stopIndex, source: .manual)
    }

    /// Handles the confirm button on the Live Activity. The app may have just
    /// been launched in the background for this, so restore state first.
    func confirmArrivalFromLiveActivity(journeyID: String, stopIndex: Int?) async {
        if journey?.id.uuidString != journeyID || liveActivityStatus != .running {
            await restore()
        }
        guard let journey, journey.id.uuidString == journeyID else { return }
        // Accept only the stop the activity was offering: the next station, or the next
        // milestone. A stale tap names a stop already passed and is ignored.
        let milestone = journey.timingSnapshot(at: clock())?.next?.stopIndex
        let target = stopIndex ?? milestone ?? journey.currentStopIndex + 1
        guard target == journey.currentStopIndex + 1 || target == milestone else { return }
        await confirmArrival(atStopIndex: target, source: .manual)
    }

    /// Recalculates from the last confirmed station, leaving now. Used when the next
    /// milestone's expected time has passed without a confirmation.
    @discardableResult
    func recalculateTiming() async -> Bool {
        guard var updated = journey, !updated.isOver, updated.timing != nil else { return false }
        let before = updated.timing
        retime(&updated, anchor: clock())
        guard updated.timing != before else { return false }
        let previous = journey!
        journey = updated
        store.save(updated)
        // The stale date comes from the same plan, so comparing content is enough.
        if updated.activityState != previous.activityState { await pushLiveActivity() }
        return true
    }

    // MARK: Opt-in assistance

    /// Turns automatic tracking on or off. Permission is requested here, not before.
    func setAutomaticTracking(_ enabled: Bool) async {
        preferences.locationDetectionEnabled = enabled
        if var updated = journey, !updated.isOver {
            updated.setTrackingMode(enabled ? .location : .manual)
            journey = updated
            store.save(updated)
        }
        if enabled {
            if hasActiveJourney { await startTracking() }
        } else {
            stopTracking()
        }
        await pushLiveActivity()
    }

    /// Lets tracking continue while the phone is locked. Only meaningful with automatic tracking on.
    func setBackgroundTracking(_ enabled: Bool) {
        preferences.backgroundTrackingEnabled = enabled
        guard case .active(let estimate, _) = tracking else { return }
        location.setAllowsBackground(enabled)
        tracking = .active(estimate: estimate, background: enabled)
    }

    func setNotifications(_ enabled: Bool) async {
        if enabled {
            let granted = await notifications.requestAuthorization()
            notificationsDenied = !granted
            preferences.notificationsEnabled = granted
            notificationsEnabled = granted
        } else {
            preferences.notificationsEnabled = false
            notificationsEnabled = false
            notificationsDenied = false
            if let journey { await notifications.cancelAll(journeyID: journey.id.uuidString) }
        }
    }

    /// Re-evaluates the tracking estimate against the clock (e.g. to notice a lost signal).
    /// Display only; it never changes progress.
    func refreshTrackingStatus() async {
        guard case .active(_, let background) = tracking, let detector, let journey else { return }
        let estimate = detector.estimate(journey: journey, status: detectorStatus, now: clock())
        let updated = TrackingStatus.active(estimate: estimate, background: background)
        guard updated != tracking else { return }
        let indicatorChanged = updated.liveIndicator != tracking.liveIndicator
        tracking = updated
        if indicatorChanged { await pushLiveActivity() }
    }

    // MARK: Private: progress

    private func apply(_ updated: JourneyProgress, previous: JourneyProgress) async {
        journey = updated
        store.save(updated)
        detector?.resetForNewStop(&detectorStatus)

        if updated.isOver {
            stopTracking()
        }
        if updated.hasArrived {
            if !previous.hasArrived {
                await liveActivities.end(for: updated, dismissal: .afterCompletion)
                liveActivityStatus = .completed
            }
        } else {
            if previous.hasArrived { await restartLiveActivity() } // undo after completion
            await refreshTrackingStatus()
            await pushLiveActivity()
        }
        if updated.phase != previous.phase {
            await notifyIfNeeded(for: updated)
        }
    }

    /// Sends the current journey state to the Live Activity. Unchanged content is skipped downstream.
    private func pushLiveActivity() async {
        guard let journey, !journey.isOver, liveActivityStatus == .running else { return }
        await liveActivities.update(for: journey, tracking: tracking.liveIndicator)
    }

    private func discardJourney() async {
        let discarded = journey
        stopTracking()
        journey = nil
        lastAutomaticSkip = nil
        store.clear()
        if let discarded {
            await notifications.cancelAll(journeyID: discarded.id.uuidString)
            await liveActivities.end(for: discarded, dismissal: .immediate)
        }
        liveActivityStatus = .idle
    }

    private func notifyIfNeeded(for journey: JourneyProgress) async {
        guard notificationsEnabled, let next = journey.nextStop else { return }
        let id = journey.id.uuidString
        switch journey.phase {
        case .approachingInterchange:
            let hint = journey.interchangeHint ?? "Change lines"
            await notifications.notify(identifier: "\(id)-interchange-\(next.index)", title: "Next stop: \(next.station.name)", body: hint)
        case .approachingDestination:
            await notifications.notify(identifier: "\(id)-destination", title: "Next stop: \(next.station.name)", body: "Your destination is the next station.")
        default:
            break
        }
    }

    private func startLiveActivity(for journey: JourneyProgress) async {
        do {
            try await liveActivities.start(for: journey, tracking: tracking.liveIndicator)
            liveActivityStatus = .running
        } catch {
            switch error {
            case .disabled: liveActivityStatus = .disabled
            case .unsupported: liveActivityStatus = .unsupported
            case .requestFailed(let message): liveActivityStatus = .failed(message)
            }
        }
    }

    private func statusWhenNotRunning() -> LiveActivityStatus {
        if liveActivities is UnsupportedLiveActivityController { return .unsupported }
        return liveActivities.areActivitiesEnabled ? .notRunning : .disabled
    }

    // MARK: Private: tracking

    private func startTracking() async {
        let background = preferences.backgroundTrackingEnabled
        tracking = .requestingPermission
        let authorization = await location.start(allowBackground: background)
        applyAuthorization(authorization, background: background)
        if case .active = tracking {
            detector = StationArrivalDetector(coordinates: coordinates(), configuration: detectorConfiguration)
            detectorStatus = StationArrivalDetector.Status()
            detectorStatus.listeningSince = clock()
            scheduleSignalWatchdog()
        }
    }

    private func applyAuthorization(_ authorization: LocationAuthorization, background: Bool) {
        switch authorization {
        case .authorized(precise: true):
            if case .active = tracking { return }
            tracking = .active(estimate: .waitingForFix, background: background)
        case .authorized(precise: false): tracking = .reducedAccuracy
        case .denied, .notDetermined: tracking = .denied
        case .restricted: tracking = .restricted
        case .unavailable: tracking = .unavailable
        }
        if case .active = tracking {} else {
            location.stop()
            detector = nil
            signalWatchdog?.cancel()
        }
    }

    private func stopTracking() {
        location.stop()
        detector = nil
        detectorStatus = StationArrivalDetector.Status()
        signalWatchdog?.cancel()
        signalWatchdog = nil
        tracking = .off
    }

    private func handle(_ sample: LocationSample) async {
        guard let detector, let journey, case .active = tracking else { return }
        let assessment = detector.assess(sample, journey: journey, status: &detectorStatus, now: clock())
        if case .reached(let stopIndex, let skipped) = assessment {
            if await confirmArrival(atStopIndex: stopIndex, source: .location) {
                lastAutomaticSkip = skipped > 0 ? (stopIndex, skipped) : nil
            }
        }
        await refreshTrackingStatus()
        scheduleSignalWatchdog()
    }

    private func handle(_ event: LocationServiceEvent) async {
        switch event {
        case .authorizationChanged(let authorization):
            guard tracking != .off, tracking != .requestingPermission else { return }
            applyAuthorization(authorization, background: preferences.backgroundTrackingEnabled)
            await pushLiveActivity()
        case .fixTemporarilyUnavailable:
            await refreshTrackingStatus()
        }
    }

    /// Wakes when the signal would count as lost so the status (and Live Activity
    /// indicator) can say so. It only re-reads the clock; it never moves the journey.
    private func scheduleSignalWatchdog() {
        signalWatchdog?.cancel()
        let delay = detectorConfiguration.signalLostAfter + 1
        signalWatchdog = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            await self?.refreshTrackingStatus()
        }
    }
}
