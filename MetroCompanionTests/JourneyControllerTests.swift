//
//  JourneyControllerTests.swift
//  MetroCompanionTests
//

import Foundation
import Testing
@testable import MetroCompanion

/// Records calls instead of talking to ActivityKit.
final class FakeLiveActivityController: LiveActivityController {
    var areActivitiesEnabled = true
    var startError: LiveActivityError?
    var runningJourneyID: UUID?
    var onActivityEndedExternally: (() -> Void)?
    private(set) var updates: [JourneyProgress] = []
    private(set) var indicators: [LiveTrackingIndicator?] = []
    private(set) var startedIndicator: LiveTrackingIndicator??
    private(set) var ends: [(journey: JourneyProgress?, dismissal: LiveActivityDismissal)] = []
    private var lastState: MetroJourneyAttributes.ContentState?

    func start(for journey: JourneyProgress, tracking: LiveTrackingIndicator?) async throws(LiveActivityError) {
        if let startError { throw startError }
        runningJourneyID = journey.id
        startedIndicator = .some(tracking)
        lastState = journey.activityState(tracking: tracking)
    }

    func update(for journey: JourneyProgress, tracking: LiveTrackingIndicator?) async {
        let state = journey.activityState(tracking: tracking)
        guard runningJourneyID == journey.id, state != lastState else { return }
        updates.append(journey)
        indicators.append(tracking)
        lastState = state
    }

    func end(for journey: JourneyProgress?, dismissal: LiveActivityDismissal) async {
        ends.append((journey, dismissal))
        runningJourneyID = nil
        lastState = nil
    }

    func reconcile(with journey: JourneyProgress?) async -> Bool {
        guard let journey, runningJourneyID == journey.id else {
            runningJourneyID = nil
            return false
        }
        return true
    }

    func simulateExternalDismissal() {
        runningJourneyID = nil
        onActivityEndedExternally?()
    }
}

final class FakeLocationService: LocationTrackingService {
    var authorization: LocationAuthorization = .notDetermined
    /// What the permission prompt resolves to.
    var grantOnRequest: LocationAuthorization = .authorized(precise: true)
    var onSample: ((LocationSample) -> Void)?
    var onEvent: ((LocationServiceEvent) -> Void)?
    private(set) var startCount = 0
    private(set) var stopCount = 0
    private(set) var backgroundRequests: [Bool] = []
    private(set) var isRunning = false

    func start(allowBackground: Bool) async -> LocationAuthorization {
        startCount += 1
        if authorization == .notDetermined { authorization = grantOnRequest }
        if case .authorized(precise: true) = authorization {
            isRunning = true
            backgroundRequests.append(allowBackground)
        }
        return authorization
    }

    func setAllowsBackground(_ allowed: Bool) { backgroundRequests.append(allowed) }
    func stop() { stopCount += 1; isRunning = false }

    func emit(_ sample: LocationSample) { onSample?(sample) }
    func revoke(to status: LocationAuthorization) {
        authorization = status
        onEvent?(.authorizationChanged(status))
    }
}

/// A clock tests can move.
final class TestClock {
    var now = Date(timeIntervalSince1970: 1_700_000_000)
    func advance(_ seconds: TimeInterval) { now = now.addingTimeInterval(seconds) }
}

final class FakeNotificationService: JourneyNotificationService {
    var grant = true
    private(set) var authorizationRequests = 0
    private(set) var delivered: [(identifier: String, title: String, body: String)] = []
    private(set) var cancelledJourneyIDs: [String] = []

    func requestAuthorization() async -> Bool { authorizationRequests += 1; return grant }
    func notify(identifier: String, title: String, body: String) async { delivered.append((identifier, title, body)) }
    func cancelAll(journeyID: String) async { cancelledJourneyIDs.append(journeyID) }
}

@MainActor
struct JourneyControllerTests {
    // Kashmere Gate → Chandni Chowk → Chawri Bazar → New Delhi → Rajiv Chowk (Yellow, 4 stops).
    let route = try! GraphRoutePlanner().route(from: "kashmere-gate", to: "rajiv-chowk", in: DemoNetworkData.network)
    // Patel Chowk → Rajiv Chowk (change) → Barakhamba Road.
    let changeRoute = try! GraphRoutePlanner().route(from: "patel-chowk", to: "barakhamba-road", in: DemoNetworkData.network)

    private func makeController(
        store: InMemoryJourneyStore = InMemoryJourneyStore(),
        activities: FakeLiveActivityController = FakeLiveActivityController(),
        location: FakeLocationService = FakeLocationService(),
        notifications: FakeNotificationService = FakeNotificationService(),
        preferences: InMemoryJourneyPreferences = InMemoryJourneyPreferences(),
        coordinates: [Station.ID: (latitude: Double, longitude: Double)] = [:]
    ) -> JourneyController {
        JourneyController(store: store, liveActivities: activities, location: location, notifications: notifications,
                          preferences: preferences, coordinates: { coordinates })
    }

    // MARK: Lifecycle

    @Test func startConfirmCompleteFinish() async {
        let store = InMemoryJourneyStore(), activities = FakeLiveActivityController()
        let controller = makeController(store: store, activities: activities)

        await controller.start(route: route, isDemo: true)
        #expect(controller.journey?.phase == .readyToStart)
        #expect(controller.liveActivityStatus == .running)
        #expect(store.load()?.id == controller.journey?.id)

        #expect(await controller.confirmArrivalAtNextStop())
        #expect(controller.journey?.currentStopIndex == 1)
        #expect(controller.journey?.phase == .inProgress)
        #expect(activities.updates.last?.currentStopIndex == 1)
        #expect(store.load()?.currentStopIndex == 1)

        for _ in 0..<2 { await controller.confirmArrivalAtNextStop() }
        #expect(controller.journey?.phase == .approachingDestination)
        await controller.confirmArrivalAtNextStop()
        #expect(controller.journey?.hasArrived == true)
        #expect(controller.liveActivityStatus == .completed)
        // Completion ends the activity but keeps it visible for a while; it is not a plain update.
        #expect(activities.ends.last?.dismissal == .afterCompletion)
        #expect(activities.ends.last?.journey?.hasArrived == true)
        #expect(activities.updates.count == 3)
        #expect(!controller.hasActiveJourney)

        await controller.finish()
        #expect(controller.journey == nil)
        #expect(store.load() == nil)
        #expect(controller.liveActivityStatus == .idle)
    }

    @Test func cancelEndsActivityImmediatelyAndClears() async {
        let store = InMemoryJourneyStore(), activities = FakeLiveActivityController(), notifications = FakeNotificationService()
        let controller = makeController(store: store, activities: activities, notifications: notifications)
        await controller.start(route: route, isDemo: true)
        await controller.confirmArrivalAtNextStop()
        let id = controller.journey!.id.uuidString

        await controller.cancel()
        #expect(controller.journey == nil)
        #expect(store.load() == nil)
        #expect(activities.ends.last?.dismissal == .immediate)
        #expect(notifications.cancelledJourneyIDs == [id])
        #expect(controller.liveActivityStatus == .idle)
    }

    @Test func finishDoesNothingForUnfinishedJourney_cancelDoesNothingForCompleted() async {
        let controller = makeController()
        await controller.start(route: route, isDemo: true)
        await controller.finish()
        #expect(controller.hasActiveJourney)
        for _ in 0..<4 { await controller.confirmArrivalAtNextStop() }
        await controller.cancel()
        #expect(controller.journey?.hasArrived == true)
    }

    @Test func startingReplacesExistingJourney() async {
        let activities = FakeLiveActivityController()
        let controller = makeController(activities: activities)
        await controller.start(route: route, isDemo: true)
        let first = controller.journey!.id
        await controller.start(route: changeRoute, isDemo: true)
        #expect(controller.journey?.id != first)
        #expect(activities.ends.first?.journey?.id == first)
        #expect(activities.ends.first?.dismissal == .immediate)
    }

    // MARK: Duplicate suppression and efficiency

    @Test func duplicateConfirmationsDoNotTouchTheActivity() async {
        let activities = FakeLiveActivityController()
        let controller = makeController(activities: activities)
        await controller.start(route: route, isDemo: true)
        await controller.confirmArrivalAtNextStop()
        let updates = activities.updates.count

        #expect(await controller.confirmArrival(atStopIndex: 1) == false)
        #expect(await controller.confirmArrival(atStopIndex: 0) == false)
        #expect(activities.updates.count == updates)
        #expect(controller.journey?.arrivals.count == 1)
    }

    @Test func undoRewindsAndUpdatesActivity() async {
        let activities = FakeLiveActivityController()
        let controller = makeController(activities: activities)
        await controller.start(route: route, isDemo: true)
        #expect(await controller.undoLastArrival() == false)
        await controller.confirmArrivalAtNextStop()
        #expect(await controller.undoLastArrival())
        #expect(controller.journey?.currentStopIndex == 0)
        #expect(activities.updates.last?.currentStopIndex == 0)
    }

    // MARK: Live Activity

    @Test func disabledActivitiesStillAllowJourney() async {
        let activities = FakeLiveActivityController()
        activities.startError = .disabled
        let controller = makeController(activities: activities)
        await controller.start(route: route, isDemo: true)
        #expect(controller.hasActiveJourney)
        #expect(controller.liveActivityStatus == .disabled)
    }

    @Test func requestFailureIsReported() async {
        let activities = FakeLiveActivityController()
        activities.startError = .requestFailed("Too many activities")
        let controller = makeController(activities: activities)
        await controller.start(route: route, isDemo: true)
        #expect(controller.liveActivityStatus == .failed("Too many activities"))
    }

    @Test func externalDismissalIsReflectedAndRecoverable() async {
        let activities = FakeLiveActivityController()
        let controller = makeController(activities: activities)
        await controller.start(route: route, isDemo: true)
        activities.simulateExternalDismissal()
        #expect(controller.liveActivityStatus == .notRunning)
        await controller.restartLiveActivity()
        #expect(controller.liveActivityStatus == .running)
    }

    @Test func liveActivityConfirmationUsesTheStopItNamesAndIgnoresStaleTaps() async {
        let controller = makeController()
        await controller.start(route: route, isDemo: true)
        let id = controller.journey!.id.uuidString

        await controller.confirmArrivalFromLiveActivity(journeyID: id, stopIndex: 1)
        #expect(controller.journey?.currentStopIndex == 1)
        // Double tap: the second tap still says stop 1.
        await controller.confirmArrivalFromLiveActivity(journeyID: id, stopIndex: 1)
        #expect(controller.journey?.currentStopIndex == 1)
        // A tap naming a stop beyond the next one is also ignored (no skipping from the island).
        await controller.confirmArrivalFromLiveActivity(journeyID: id, stopIndex: 3)
        #expect(controller.journey?.currentStopIndex == 1)
        // Legacy content without an index means "the next stop".
        await controller.confirmArrivalFromLiveActivity(journeyID: id, stopIndex: nil)
        #expect(controller.journey?.currentStopIndex == 2)
        // Wrong journey.
        await controller.confirmArrivalFromLiveActivity(journeyID: UUID().uuidString, stopIndex: 3)
        #expect(controller.journey?.currentStopIndex == 2)
    }

    // MARK: Reconciliation after relaunch

    @Test func restoreReattachesToRunningActivity() async {
        var journey = JourneyProgress(route: route, isDemo: true)
        journey.confirmArrivalAtNextStop()
        let activities = FakeLiveActivityController()
        activities.runningJourneyID = journey.id
        let controller = makeController(store: InMemoryJourneyStore(journey), activities: activities)

        await controller.restore()
        #expect(controller.journey == journey)
        #expect(controller.journey?.phase == .inProgress)
        #expect(controller.liveActivityStatus == .running)
    }

    @Test func restoreWithoutActivityReportsNotRunning() async {
        let journey = JourneyProgress(route: route, isDemo: true)
        let controller = makeController(store: InMemoryJourneyStore(journey))
        await controller.restore()
        #expect(controller.hasActiveJourney)
        #expect(controller.liveActivityStatus == .notRunning)
    }

    @Test func restoreOfCompletedJourneyDoesNotOfferRestart() async {
        var journey = JourneyProgress(route: route, isDemo: true)
        journey.confirmArrival(atStopIndex: 4)
        let activities = FakeLiveActivityController()
        let controller = makeController(store: InMemoryJourneyStore(journey), activities: activities)
        await controller.restore()
        #expect(controller.liveActivityStatus == .completed)
        await controller.restartLiveActivity()
        #expect(controller.liveActivityStatus == .completed)
        #expect(activities.runningJourneyID == nil)
    }

    @Test func restoreWithNothingPersistedEndsOrphans() async {
        let activities = FakeLiveActivityController()
        activities.runningJourneyID = UUID()
        let controller = makeController(activities: activities)
        await controller.restore()
        #expect(controller.journey == nil)
        #expect(controller.liveActivityStatus == .idle)
        #expect(activities.runningJourneyID == nil)
    }

    @Test func backgroundLaunchFromLiveActivityRestoresThenConfirms() async {
        let journey = JourneyProgress(route: route, isDemo: true)
        let store = InMemoryJourneyStore(journey)
        let activities = FakeLiveActivityController()
        activities.runningJourneyID = journey.id
        let controller = makeController(store: store, activities: activities)

        await controller.confirmArrivalFromLiveActivity(journeyID: journey.id.uuidString, stopIndex: 1)
        #expect(controller.journey?.currentStopIndex == 1)
        #expect(controller.liveActivityStatus == .running)
        #expect(store.load()?.currentStopIndex == 1)
        #expect(activities.updates.last?.currentStopIndex == 1)
    }

    // MARK: Notifications

    @Test func notificationsFireOncePerMilestoneAndOnlyWhenEnabled() async {
        let notifications = FakeNotificationService()
        let controller = makeController(notifications: notifications)
        await controller.start(route: changeRoute, isDemo: true)
        // Not enabled: nothing is requested or sent.
        await controller.confirmArrivalAtNextStop()
        #expect(notifications.authorizationRequests == 0)
        #expect(notifications.delivered.isEmpty)
        await controller.undoLastArrival()

        await controller.setNotifications(true)
        #expect(notifications.authorizationRequests == 1)
        #expect(controller.notificationsEnabled)

        // Ready → at Rajiv Chowk (interchange): next stop is the destination.
        await controller.confirmArrivalAtNextStop()
        #expect(notifications.delivered.map(\.identifier) == ["\(controller.journey!.id.uuidString)-destination"])
        #expect(notifications.delivered.last?.title == "Next stop: Barakhamba Road")
        // Undo and redo the same milestone: same identifier, so the system replaces rather than duplicates.
        await controller.undoLastArrival()
        await controller.confirmArrivalAtNextStop()
        #expect(Set(notifications.delivered.map(\.identifier)).count == 1)
        await controller.confirmArrivalAtNextStop() // arrive: no further notification
        #expect(notifications.delivered.count == 2)
    }

    @Test func interchangeNotificationNamesTheChange() async {
        let notifications = FakeNotificationService()
        let preferences = InMemoryJourneyPreferences()
        preferences.notificationsEnabled = true
        let longer = try! GraphRoutePlanner().route(from: "kashmere-gate", to: "barakhamba-road", in: DemoNetworkData.network)
        let controller = makeController(notifications: notifications, preferences: preferences)
        await controller.start(route: longer, isDemo: true)
        let interchangeIndex = longer.interchanges.first!.index
        await controller.confirmArrival(atStopIndex: interchangeIndex - 1)
        let last = notifications.delivered.last
        #expect(last?.identifier.hasSuffix("-interchange-\(interchangeIndex)") == true)
        #expect(last?.title == "Next stop: Rajiv Chowk")
        #expect(last?.body == "Change at Rajiv Chowk for Blue Line")
    }

    @Test func deniedNotificationPermissionIsReported() async {
        let notifications = FakeNotificationService()
        notifications.grant = false
        let controller = makeController(notifications: notifications)
        await controller.setNotifications(true)
        #expect(!controller.notificationsEnabled)
        #expect(controller.notificationsDenied)
    }

    // MARK: Automatic tracking

    private static let coordinates: [Station.ID: (latitude: Double, longitude: Double)] = [
        "kashmere-gate": (28.667, 77.228), "chandni-chowk": (28.658, 77.230), "chawri-bazar": (28.649, 77.226),
        "new-delhi": (28.643, 77.222), "rajiv-chowk": (28.633, 77.219),
    ]

    private func sample(_ id: Station.ID, north meters: Double = 0, accuracy: Double = 25, clock: TestClock) -> LocationSample {
        let c = Self.coordinates[id]!
        return LocationSample(latitude: c.latitude + meters / 111_000, longitude: c.longitude, accuracy: accuracy, timestamp: clock.now)
    }

    private func settle() async { for _ in 0..<10 { await Task.yield() } }

    private func trackingController(
        location: FakeLocationService,
        activities: FakeLiveActivityController = FakeLiveActivityController(),
        preferences: InMemoryJourneyPreferences = InMemoryJourneyPreferences(),
        clock: TestClock
    ) -> JourneyController {
        JourneyController(store: InMemoryJourneyStore(), liveActivities: activities, location: location,
                          notifications: FakeNotificationService(), preferences: preferences,
                          coordinates: { Self.coordinates }, clock: { clock.now })
    }

    @Test func trackingIsOptInAndPermissionIsAskedOnlyThen() async {
        let location = FakeLocationService(), clock = TestClock()
        let controller = trackingController(location: location, clock: clock)
        await controller.start(route: route, isDemo: false)
        #expect(location.startCount == 0)
        #expect(controller.tracking == .off)
        #expect(controller.journey?.trackingMode == .manual)

        await controller.setAutomaticTracking(true)
        #expect(location.startCount == 1)
        #expect(location.backgroundRequests == [false]) // background is a separate opt-in
        #expect(controller.tracking == .active(estimate: .waitingForFix, background: false))
        #expect(controller.journey?.trackingMode == .location)

        controller.setBackgroundTracking(true)
        #expect(location.backgroundRequests == [false, true])
        #expect(controller.tracking == .active(estimate: .waitingForFix, background: true))
    }

    @Test func gpsConfirmationNeedsTwoFixesAndUsesTheSameJourneyState() async {
        let location = FakeLocationService(), activities = FakeLiveActivityController(), clock = TestClock()
        let preferences = InMemoryJourneyPreferences()
        preferences.locationDetectionEnabled = true
        let controller = trackingController(location: location, activities: activities, preferences: preferences, clock: clock)
        await controller.start(route: route, isDemo: false)
        #expect(activities.startedIndicator == .some(.automatic))

        location.emit(sample("kashmere-gate", north: -400, clock: clock)); await settle()
        clock.advance(60)
        location.emit(sample("chandni-chowk", clock: clock)); await settle()
        #expect(controller.journey?.currentStopIndex == 0) // one fix is never enough
        #expect(controller.tracking == .active(estimate: .approaching(stopIndex: 1, observations: 1, required: 2), background: false))

        clock.advance(5)
        location.emit(sample("chandni-chowk", north: 15, clock: clock)); await settle()
        #expect(controller.journey?.currentStopIndex == 1)
        #expect(controller.journey?.arrivals.last?.source == .location)
        #expect(activities.updates.last?.currentStopIndex == 1)
        #expect(activities.indicators.last == .automatic)
    }

    @Test func signalLossHoldsProgressAndRecovers() async {
        let location = FakeLocationService(), activities = FakeLiveActivityController(), clock = TestClock()
        let preferences = InMemoryJourneyPreferences()
        preferences.locationDetectionEnabled = true
        let controller = trackingController(location: location, activities: activities, preferences: preferences, clock: clock)
        await controller.start(route: route, isDemo: false)
        location.emit(sample("kashmere-gate", clock: clock)); await settle()

        // Underground: nothing usable for two minutes.
        clock.advance(120)
        await controller.refreshTrackingStatus()
        guard case .active(.signalLost, _) = controller.tracking else {
            Issue.record("expected signalLost, got \(controller.tracking)"); return
        }
        #expect(controller.journey?.currentStopIndex == 0)
        #expect(activities.indicators.last == .signalLost)
        // Refreshing again changes nothing and sends nothing.
        let sent = activities.updates.count
        await controller.refreshTrackingStatus()
        #expect(activities.updates.count == sent)

        // Signal returns two stations on: skip-level evidence (3 spread-out fixes) is required.
        for _ in 0..<2 {
            clock.advance(6)
            location.emit(sample("chawri-bazar", clock: clock)); await settle()
        }
        #expect(controller.journey?.currentStopIndex == 0)
        #expect(activities.indicators.last == .automatic)
        clock.advance(6)
        location.emit(sample("chawri-bazar", clock: clock)); await settle()
        #expect(controller.journey?.currentStopIndex == 2)
        #expect(controller.lastAutomaticSkip?.skipped == 1)
    }

    @Test func manualConfirmationStillWorksAndResetsEvidence() async {
        let location = FakeLocationService(), clock = TestClock()
        let preferences = InMemoryJourneyPreferences()
        preferences.locationDetectionEnabled = true
        let controller = trackingController(location: location, preferences: preferences, clock: clock)
        await controller.start(route: route, isDemo: false)
        location.emit(sample("kashmere-gate", north: -400, clock: clock)); await settle()
        clock.advance(60)
        location.emit(sample("chandni-chowk", clock: clock)); await settle()
        #expect(await controller.confirmArrivalAtNextStop())
        // The pending GPS evidence for Chandni Chowk is discarded, not reused for Chawri Bazar.
        clock.advance(40)
        location.emit(sample("chawri-bazar", clock: clock)); await settle()
        #expect(controller.journey?.currentStopIndex == 1)
    }

    @Test func permissionOutcomes() async {
        for (granted, expected) in [
            (LocationAuthorization.denied, TrackingStatus.denied),
            (.restricted, .restricted),
            (.authorized(precise: false), .reducedAccuracy),
        ] {
            let location = FakeLocationService(), clock = TestClock()
            location.grantOnRequest = granted
            let controller = trackingController(location: location, clock: clock)
            await controller.start(route: route, isDemo: false)
            await controller.setAutomaticTracking(true)
            #expect(controller.tracking == expected)
            #expect(!location.isRunning)
            #expect(await controller.confirmArrivalAtNextStop()) // manual still works
        }
    }

    @Test func revokedPermissionMidJourneyStopsTracking() async {
        let location = FakeLocationService(), activities = FakeLiveActivityController(), clock = TestClock()
        let preferences = InMemoryJourneyPreferences()
        preferences.locationDetectionEnabled = true
        let controller = trackingController(location: location, activities: activities, preferences: preferences, clock: clock)
        await controller.start(route: route, isDemo: false)
        location.revoke(to: .denied); await settle()
        #expect(controller.tracking == .denied)
        #expect(!location.isRunning)
        #expect(controller.tracking.liveIndicator == nil)
    }

    @Test func trackingStopsWhenJourneyEndsOrIsDisabled() async {
        let location = FakeLocationService(), clock = TestClock()
        let preferences = InMemoryJourneyPreferences()
        preferences.locationDetectionEnabled = true
        let controller = trackingController(location: location, preferences: preferences, clock: clock)

        await controller.start(route: route, isDemo: false)
        #expect(location.isRunning)
        await controller.setAutomaticTracking(false)
        #expect(!location.isRunning)
        #expect(controller.tracking == .off)

        await controller.setAutomaticTracking(true)
        #expect(location.isRunning)
        await controller.confirmArrival(atStopIndex: 4) // completed
        #expect(!location.isRunning)

        await controller.finish()
        await controller.start(route: route, isDemo: false)
        await controller.cancel()
        #expect(!location.isRunning)
        #expect(controller.tracking == .off)
    }

    @Test func relaunchRestartsTrackingForActiveJourney() async {
        let journey = JourneyProgress(route: route, isDemo: false, trackingMode: .location)
        let location = FakeLocationService(), activities = FakeLiveActivityController(), clock = TestClock()
        location.authorization = .authorized(precise: true)
        activities.runningJourneyID = journey.id
        let preferences = InMemoryJourneyPreferences()
        preferences.locationDetectionEnabled = true
        let controller = JourneyController(store: InMemoryJourneyStore(journey), liveActivities: activities, location: location,
                                           preferences: preferences, coordinates: { Self.coordinates }, clock: { clock.now })
        await controller.restore()
        #expect(location.isRunning)
        #expect(controller.liveActivityStatus == .running)
        #expect(activities.indicators.last == .automatic) // the reattached activity shows the indicator
    }

    // MARK: Timing

    @Test func startingLateRecalculatesFromNowAndRecalculateUsesConfirmedStop() async throws {
        let data = GTFSFixture.data
        let r = try GraphRoutePlanner().route(from: GTFSFixture.stationID(named: "Tis Hazari"),
                                              to: GTFSFixture.stationID(named: "Chandni Chowk"), in: data.network)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        let nine = calendar.date(from: DateComponents(year: 2025, month: 3, day: 3, hour: 9))!
        let engine = JourneyTimingEngine(timetable: data.timetable)
        let clock = TestClock()
        clock.now = nine.addingTimeInterval(20 * 60) // 09:20: the 09:03 train has long gone
        var requests: [(from: Int, departure: Date)] = []
        let activities = FakeLiveActivityController()
        let controller = JourneyController(
            store: InMemoryJourneyStore(), liveActivities: activities, clock: { clock.now },
            timingProvider: { route, from, departure, choice in
                requests.append((from, departure))
                return engine.plan(route: route, fromStopIndex: from, departure: departure, choice: choice, now: clock.now)
            })

        let shown = engine.plan(route: r, departure: nine, now: nine)
        await controller.start(route: r, isDemo: false, timing: shown)
        #expect(requests.count == 1)
        #expect(requests[0].departure == clock.now)
        let started = try #require(controller.journey?.timing?.firstDeparture)
        #expect(started >= clock.now)

        // Confirming Kashmere Gate (late) re-plans from there by itself.
        let kashmereGate = r.stops.firstIndex { $0.station.name == "Kashmere Gate" }!
        clock.advance(30 * 60)
        await controller.confirmArrival(atStopIndex: kashmereGate)
        #expect(requests.last?.from == kashmereGate)
        #expect(requests.last?.departure == clock.now)
        #expect(controller.journey?.timing?.fromStopIndex == kashmereGate)
        #expect(controller.journey?.timing?.changes.isEmpty == true)
        #expect(activities.updates.last?.timing?.fromStopIndex == kashmereGate)
        // Recalculating at the same moment changes nothing…
        #expect(await controller.recalculateTiming() == false)
        // …but after the plan has gone stale, it re-plans from the same checkpoint at the new time.
        clock.advance(20 * 60)
        #expect(await controller.recalculateTiming())
        #expect(controller.journey?.timing?.fromStopIndex == kashmereGate)
        #expect(controller.journey?.timing?.checkpointTime == clock.now)
    }

    @Test func liveActivityConfirmationAcceptsTheNextMilestone() async throws {
        let data = GTFSFixture.data
        let r = try GraphRoutePlanner().route(from: GTFSFixture.stationID(named: "Rithala"),
                                              to: GTFSFixture.stationID(named: "Samaypur Badli"), in: data.network)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        let six = calendar.date(from: DateComponents(year: 2025, month: 3, day: 3, hour: 18))!
        let clock = TestClock()
        clock.now = six
        let plan = JourneyTimingEngine(timetable: data.timetable).plan(route: r, departure: six, now: six)
        let controller = JourneyController(store: InMemoryJourneyStore(), liveActivities: FakeLiveActivityController(), clock: { clock.now })
        await controller.start(route: r, isDemo: false, timing: plan)
        let id = controller.journey!.id.uuidString
        let first = plan.changes[0].stopIndex, second = plan.changes[1].stopIndex

        // A stop beyond the next milestone is refused; the milestone itself is accepted.
        await controller.confirmArrivalFromLiveActivity(journeyID: id, stopIndex: second)
        #expect(controller.journey?.currentStopIndex == 0)
        await controller.confirmArrivalFromLiveActivity(journeyID: id, stopIndex: first)
        #expect(controller.journey?.currentStopIndex == first)
        // A repeat tap on the same milestone does nothing.
        await controller.confirmArrivalFromLiveActivity(journeyID: id, stopIndex: first)
        #expect(controller.journey?.currentStopIndex == first)
        // confirmNextMilestone moves to the next change.
        #expect(await controller.confirmNextMilestone())
        #expect(controller.journey?.currentStopIndex == second)
    }
}
