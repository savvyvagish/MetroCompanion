//
//  ETAModelTests.swift
//  MetroCompanionTests
//
//  The checkpoint/segment ETA model. Reference times come from an independent
//  Python pass over stop_times.txt (weekday service, Mon 3 Mar 2025).
//

import Foundation
import Testing
@testable import MetroCompanion

@MainActor
struct ApproximateDurationTests {
    @Test func wholeMinutesNoSeconds() {
        #expect(ApproximateDuration.format(seconds: 50 * 60) == "~50m")
        #expect(ApproximateDuration.format(seconds: 30 * 60) == "~30m")
        #expect(ApproximateDuration.format(seconds: 10 * 60) == "~10m")
        // The old displays: 50:12, 30:12, 00:30:12.
        #expect(ApproximateDuration.format(seconds: 50 * 60 + 12) == "~50m")
        #expect(ApproximateDuration.format(seconds: 30 * 60 + 12) == "~30m")
        #expect(ApproximateDuration.format(TimeInterval(30 * 60 + 12)) == "~30m")
    }

    @Test func roundingHoursAndEdges() {
        #expect(ApproximateDuration.format(seconds: 29 * 60 + 30) == "~30m")
        #expect(ApproximateDuration.format(seconds: 29 * 60 + 29) == "~29m")
        #expect(ApproximateDuration.format(seconds: 20) == "<1m")
        #expect(ApproximateDuration.format(seconds: -40) == "<1m")
        #expect(ApproximateDuration.format(seconds: 60 * 60) == "~1h")
        #expect(ApproximateDuration.format(seconds: 65 * 60) == "~1h 5m")
        for seconds in stride(from: 0, through: 3 * 3600, by: 37) {
            let text = ApproximateDuration.format(seconds: seconds)
            #expect(!text.contains(":"), "\(seconds) → \(text)")
            #expect(!text.contains("s"), "\(seconds) → \(text)")
        }
        #expect(ApproximateDuration.spoken(seconds: 30 * 60) == "about 30 minutes")
    }
}

@MainActor
struct ETAModelTests {
    let data = GTFSFixture.data
    var engine: JourneyTimingEngine { JourneyTimingEngine(timetable: data.timetable) }
    func id(_ name: String) -> Station.ID { GTFSFixture.stationID(named: name) }
    func delhi(_ h: Int, _ m: Int, _ s: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        return calendar.date(from: DateComponents(year: 2025, month: 3, day: 3, hour: h, minute: m, second: s))!
    }
    func route(_ from: String, _ to: String) throws -> Route {
        try GraphRoutePlanner().route(from: id(from), to: id(to), in: data.network)
    }

    /// A controller wired to the real engine and a movable clock.
    func controller(clock: TestClock, activities: FakeLiveActivityController = FakeLiveActivityController()) -> JourneyController {
        let engine = engine
        return JourneyController(
            store: InMemoryJourneyStore(), liveActivities: activities, clock: { clock.now },
            timingProvider: { route, from, departure, choice in
                engine.plan(route: route, fromStopIndex: from, departure: departure, choice: choice, now: clock.now)
            })
    }

    // MARK: Initial estimate

    @Test func initialPlanIsOrderedSegmentsSummingToTheTotal() throws {
        let r = try route("Tis Hazari", "Chandni Chowk")
        let plan = engine.plan(route: r, departure: delhi(9, 0))
        let kg = try #require(r.stops.firstIndex { $0.station.name == "Kashmere Gate" })

        // 09:00 → wait to 09:03:17 → ride to 09:05:22 → change to 09:09:37 → ride to 09:11:53.
        #expect(plan.segments.map(\.kind) == [.wait, .ride, .transfer, .ride])
        #expect(plan.segments.map(\.seconds) == [197, 125, 255, 136])
        #expect(plan.segments.map(\.source) == [.scheduled, .scheduled, .scheduled, .scheduled])
        #expect(plan.segments[2].fromStopIndex == kg && plan.segments[2].toStopIndex == kg)
        #expect(plan.totalSeconds == 713)
        #expect(ApproximateDuration.format(seconds: plan.totalSeconds!) == "~12m")
        // Reaching the change station excludes the change itself.
        #expect(plan.changes[0].secondsFromCheckpoint == 197 + 125)
        #expect(plan.secondsFromCheckpoint(toStopIndex: r.stops.count - 1) == 713)
    }

    // MARK: Confirming an interchange

    @Test func confirmingTheInterchangeRecalculatesFromThere() async throws {
        let r = try route("Tis Hazari", "Chandni Chowk")
        let kg = try #require(r.stops.firstIndex { $0.station.name == "Kashmere Gate" })
        let clock = TestClock(); clock.now = delhi(9, 0)
        let activities = FakeLiveActivityController()
        let c = controller(clock: clock, activities: activities)
        await c.start(route: r, isDemo: false, timing: engine.plan(route: r, departure: delhi(9, 0)))
        #expect(c.journey?.timing?.totalSeconds == 713)

        clock.now = delhi(9, 5, 30)
        await c.confirmArrival(atStopIndex: kg)
        let plan = try #require(c.journey?.timing)
        #expect(plan.fromStopIndex == kg)
        #expect(plan.checkpointTime == delhi(9, 5, 30))
        // Completed ride removed; the change at Kashmere Gate counted once, as the first segment.
        #expect(plan.segments.map(\.kind) == [.transfer, .ride])
        #expect(plan.segments.filter { $0.kind == .transfer }.count == 1)
        #expect(plan.segments.allSatisfy { $0.fromStopIndex >= kg })
        #expect(plan.tripIDs == ["10217"])
        #expect(plan.totalSeconds == 383) // 09:05:30 → 09:11:53
        #expect(c.journey?.etaContent(now: clock.now)?.destinationDurationText == "~6m")
        #expect(c.journey?.etaContent(now: clock.now)?.nextChange == nil) // destination promoted
        #expect(activities.updates.last?.timing == plan) // the Live Activity got the same plan
    }

    @Test func earlyConfirmationCatchesAnEarlierTrainInsteadOfSubtracting() async throws {
        let r = try route("Tis Hazari", "Chandni Chowk")
        let kg = try #require(r.stops.firstIndex { $0.station.name == "Kashmere Gate" })
        let clock = TestClock(); clock.now = delhi(9, 0)
        let c = controller(clock: clock)
        await c.start(route: r, isDemo: false, timing: engine.plan(route: r, departure: delhi(9, 0)))

        clock.now = delhi(9, 4)
        await c.confirmArrival(atStopIndex: kg)
        let plan = try #require(c.journey?.timing)
        #expect(plan.tripIDs == ["10777"]) // 09:08:14 → 09:10:30
        #expect(plan.totalSeconds == 390)
        #expect(plan.estimatedArrival == delhi(9, 10, 30))
    }

    @Test func lateConfirmationCatchesTheNextTrain() async throws {
        let r = try route("Tis Hazari", "Chandni Chowk")
        let kg = try #require(r.stops.firstIndex { $0.station.name == "Kashmere Gate" })
        let clock = TestClock(); clock.now = delhi(9, 0)
        let c = controller(clock: clock)
        await c.start(route: r, isDemo: false, timing: engine.plan(route: r, departure: delhi(9, 0)))

        clock.now = delhi(9, 10)
        await c.confirmArrival(atStopIndex: kg)
        let plan = try #require(c.journey?.timing)
        #expect(plan.tripIDs == ["10778"]) // 09:13:10 → 09:15:26; the planned 09:09:37 is gone
        #expect(plan.totalSeconds == 326)
        // Not "713 minus elapsed" (which would be 113 s) and not negative.
        #expect(c.journey?.etaContent(now: clock.now)?.destinationDurationText == "~5m")
        #expect(c.journey?.etaContent(now: clock.now)?.mayBeOutOfDate == false)
    }

    // MARK: Multiple interchanges

    @Test func eachInterchangeRemovesCompletedSegments() async throws {
        let r = try route("Rithala", "Samaypur Badli")
        let clock = TestClock(); clock.now = delhi(18, 0)
        let c = controller(clock: clock)
        await c.start(route: r, isDemo: false, timing: engine.plan(route: r, departure: delhi(18, 0)))
        let initial = try #require(c.journey?.timing)
        #expect(initial.segments.map(\.kind) == [.wait, .ride, .transfer, .ride, .transfer, .ride])
        let first = initial.changes[0], second = initial.changes[1]

        clock.now = first.arrival
        await c.confirmNextMilestone()
        var plan = try #require(c.journey?.timing)
        #expect(plan.segments.map(\.kind) == [.transfer, .ride, .transfer, .ride])
        #expect(plan.segments.first?.fromStopIndex == first.stopIndex)
        #expect(plan.changes.map(\.stopIndex) == [second.stopIndex])
        #expect(plan.totalSeconds == plan.segments.reduce(0) { $0 + $1.seconds })
        let afterFirst = try #require(plan.totalSeconds)
        #expect(afterFirst < initial.totalSeconds!)

        clock.now = plan.changes[0].arrival
        await c.confirmNextMilestone()
        plan = try #require(c.journey?.timing)
        #expect(plan.segments.map(\.kind) == [.transfer, .ride])
        #expect(plan.changes.isEmpty)
        #expect(c.journey?.etaContent(now: clock.now)?.nextChange == nil)
        #expect(c.journey?.etaContent(now: clock.now)?.secondsToDestination == plan.totalSeconds)
    }

    @Test func undoRestoresTheEarlierCheckpoint() async throws {
        let r = try route("Tis Hazari", "Chandni Chowk")
        let kg = try #require(r.stops.firstIndex { $0.station.name == "Kashmere Gate" })
        let clock = TestClock(); clock.now = delhi(9, 0)
        let c = controller(clock: clock)
        let initial = engine.plan(route: r, departure: delhi(9, 0))
        await c.start(route: r, isDemo: false, timing: initial)
        clock.now = delhi(9, 5, 30)
        await c.confirmArrival(atStopIndex: kg)
        await c.undoLastArrival()
        #expect(c.journey?.timing == initial)
    }

    // MARK: Missing or approximate data

    @Test func approximateConfirmationAddsTheAssumedChangeOnce() throws {
        // Sunday: no trips, so typical run times. Confirming the interchange keeps one assumed change.
        let r = try route("Tis Hazari", "Chandni Chowk")
        let kg = try #require(r.stops.firstIndex { $0.station.name == "Kashmere Gate" })
        let sunday = Calendar(identifier: .gregorian).date(byAdding: .day, value: -1, to: delhi(9, 0))!
        let initial = engine.plan(route: r, departure: sunday)
        #expect(initial.basis == .typicalRunTimes)
        #expect(initial.segments.map(\.kind) == [.ride, .transfer, .ride])
        #expect(initial.segments[1].source == .assumedTransfer)
        #expect(initial.excludesWaiting)

        let after = engine.plan(route: r, fromStopIndex: kg, departure: sunday.addingTimeInterval(300))
        #expect(after.segments.map(\.kind) == [.transfer, .ride])
        #expect(after.segments[0].seconds == 180)
        // The remaining = the original minus the completed first ride, with the change counted once.
        #expect(after.totalSeconds == initial.totalSeconds! - initial.segments[0].seconds)
    }

    @Test func missingDurationsGiveNoNumber() throws {
        let demoRoute = try GraphRoutePlanner().route(from: "kashmere-gate", to: "rajiv-chowk", in: DemoNetworkData.network)
        let plan = engine.plan(route: demoRoute, departure: delhi(9, 0))
        #expect(plan.basis == .unavailable)
        #expect(plan.totalSeconds == nil)
        #expect(plan.segments.isEmpty)
        let j = JourneyProgress(route: demoRoute, isDemo: true, timing: plan)
        #expect(j.etaContent(now: .now) == nil)
    }

    // MARK: App and Live Activity agree

    @Test func appAndLiveActivityShowTheSameValues() async throws {
        let r = try route("Rithala", "Samaypur Badli")
        let clock = TestClock(); clock.now = delhi(18, 0)
        let activities = FakeLiveActivityController()
        let c = controller(clock: clock, activities: activities)
        await c.start(route: r, isDemo: false, timing: engine.plan(route: r, departure: delhi(18, 0)))
        clock.now = try #require(c.journey?.timing?.changes.first?.arrival)
        await c.confirmNextMilestone()

        let journey = try #require(c.journey)
        let shownInApp = try #require(journey.etaContent(now: clock.now))
        let sentToActivity = try #require(activities.updates.last?.activityState(tracking: nil, now: clock.now).eta)
        #expect(shownInApp == sentToActivity)
        #expect(shownInApp.primaryDurationText == ApproximateDuration.format(seconds: journey.timing!.changes[0].secondsFromCheckpoint))
    }
}
