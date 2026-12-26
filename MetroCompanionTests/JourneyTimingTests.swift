//
//  JourneyTimingTests.swift
//  MetroCompanionTests
//
//  Expected times come from an independent pass over stop_times.txt in Python.
//

import Foundation
import Testing
@testable import MetroCompanion

@MainActor
struct JourneyTimingTests {
    let data = GTFSFixture.data
    var engine: JourneyTimingEngine { JourneyTimingEngine(timetable: data.timetable) }

    func id(_ name: String) -> Station.ID { GTFSFixture.stationID(named: name) }
    func route(_ from: String, _ to: String) throws -> Route {
        try GraphRoutePlanner().route(from: id(from), to: id(to), in: data.network)
    }
    /// A wall-clock time in Delhi.
    func delhi(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int, _ s: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        return calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min, second: s))!
    }

    // MARK: Scheduled ETAs

    @Test func destinationAndInterchangeETAFromScheduledTrips() throws {
        let r = try route("Tis Hazari", "Chandni Chowk")
        let plan = engine.plan(route: r, departure: delhi(2025, 3, 3, 9, 0), now: delhi(2025, 3, 3, 8, 55))

        #expect(plan.basis == .scheduled)
        #expect(plan.tripIDs == ["457", "10217"])
        #expect(plan.firstDeparture == delhi(2025, 3, 3, 9, 3, 17))
        #expect(plan.estimatedArrival == delhi(2025, 3, 3, 9, 11, 53))

        #expect(plan.milestones.count == 2)
        let change = plan.milestones[0]
        #expect(change.kind == .lineChange)
        #expect(change.stationName == "Kashmere Gate")
        #expect(change.toLineName == "Yellow Line")
        #expect(change.arrival == delhi(2025, 3, 3, 9, 5, 22))
        #expect(change.connectingDeparture == delhi(2025, 3, 3, 9, 9, 37)) // includes the scheduled wait
        #expect(plan.milestones[1].kind == .destination)
        #expect(plan.stopArrivals.last == plan.estimatedArrival)
        #expect(plan.note?.contains("Not live") == true)
    }

    @Test func multipleLineChangesFollowTheSelectedRoute() throws {
        let r = try route("Rithala", "Samaypur Badli")
        #expect(r.lines.map(\.id) == ["red", "pink", "yellow"])
        let plan = engine.plan(route: r, departure: delhi(2025, 3, 3, 18, 0))
        #expect(plan.basis == .scheduled)
        #expect(plan.changes.map(\.stationName) == ["Netaji Subash Place", "Azadpur"])
        #expect(plan.changes.map(\.toLineName) == ["Pink Line", "Yellow Line"])
        let times = plan.milestones.map(\.arrival)
        #expect(times == times.sorted())
        for change in plan.changes {
            let connecting = try #require(change.connectingDeparture)
            #expect(connecting.timeIntervalSince(change.arrival) >= 180) // the assumed minimum change time
        }
        // Every route stop got a time, in order.
        let arrivals = plan.stopArrivals.compactMap { $0 }
        #expect(arrivals.count == r.stops.count)
        #expect(arrivals == arrivals.sorted())
    }

    @Test func walkingTransferBecomesAWalkMilestone() throws {
        let r = try route("Rajiv Chowk", "Noida Sector 142")
        let plan = engine.plan(route: r, departure: delhi(2025, 3, 3, 10, 0))
        #expect(plan.basis == .scheduled)
        let walk = try #require(plan.changes.first { $0.kind == .walk })
        #expect(walk.stationName == "Noida Sec-52")
        #expect(walk.walkToStationName == "Noida Sector 51")
        #expect(walk.toLineName == "Aqua Line")
    }

    // MARK: Service calendars

    @Test func saturdayServiceAppliesOnlyWhereItHasTrips() throws {
        // Saturday 1 Mar 2025 (inside the calendar). Saturday trips exist only Shaheed Sthal → Rithala.
        let westbound = engine.plan(route: try route("Dilshad Garden", "Rithala"), departure: delhi(2025, 3, 1, 10, 0))
        #expect(westbound.basis == .scheduled)
        #expect(westbound.firstDeparture == delhi(2025, 3, 1, 16, 21, 3))
        #expect(westbound.estimatedArrival == delhi(2025, 3, 1, 17, 10, 53))

        // Eastbound has no Saturday trips: no invented schedule, only an approximate estimate.
        let eastbound = engine.plan(route: try route("Rithala", "Dilshad Garden"), departure: delhi(2025, 3, 1, 10, 0))
        #expect(eastbound.basis == .typicalRunTimes)
        #expect(eastbound.firstDeparture == nil)
        #expect(eastbound.tripIDs.isEmpty)
        #expect(eastbound.note?.contains("Waiting for trains isn't included") == true)
    }

    @Test func sundayHasNoTripsSoOnlyApproximate() throws {
        let plan = engine.plan(route: try route("Tis Hazari", "Chandni Chowk"), departure: delhi(2025, 3, 2, 10, 0))
        #expect(plan.basis == .typicalRunTimes)
        #expect(plan.note?.contains("no trips") == true)
    }

    @Test func expiredCalendarUsesTheSameWeekdayPatternLabelledAsSuch() throws {
        // Monday 26 Oct 2026, after the calendar ended (31 Dec 2025).
        let plan = engine.plan(route: try route("Tis Hazari", "Chandni Chowk"), departure: delhi(2026, 10, 26, 9, 0))
        #expect(plan.basis == .timetablePattern)
        #expect(plan.basisLabel == "Timetable pattern")
        #expect(plan.firstDeparture == delhi(2026, 10, 26, 9, 3, 17))
        #expect(plan.estimatedArrival == delhi(2026, 10, 26, 9, 11, 53))
        #expect(plan.note?.contains("may not match") == true)
    }

    @Test func expiredSaturdayDoesNotBorrowWeekdayTimes() throws {
        // Saturday 24 Oct 2026: the Saturday pattern has no Yellow/Red trips here, and the
        // weekday pattern is never substituted for a Saturday.
        let plan = engine.plan(route: try route("Tis Hazari", "Chandni Chowk"), departure: delhi(2026, 10, 24, 9, 0))
        #expect(plan.basis == .typicalRunTimes)
        #expect(plan.tripIDs.isEmpty)
    }

    @Test func explicitPatternChoice() throws {
        let plan = engine.plan(route: try route("Tis Hazari", "Chandni Chowk"), departure: delhi(2026, 10, 24, 9, 0),
                               choice: .pattern(serviceID: "weekday"))
        #expect(plan.basis == .timetablePattern)
        #expect(plan.choice == .pattern(serviceID: "weekday"))
        #expect(plan.tripIDs == ["457", "10217"])
    }

    // MARK: Midnight

    @Test func afterMidnightUsesPreviousServiceDayAndRealClockDate() throws {
        // Monday's trip 1058 reaches Samaypur Badli at 25:07:17, i.e. 01:07:17 on Tuesday.
        let plan = engine.plan(route: try route("Haiderpur Badli Mor", "Samaypur Badli"), departure: delhi(2025, 3, 4, 1, 0))
        #expect(plan.basis == .scheduled)
        #expect(plan.tripIDs == ["1058"])
        #expect(plan.estimatedArrival == delhi(2025, 3, 4, 1, 7, 17))
        #expect(plan.note?.contains("after-midnight") == true)
    }

    // MARK: Missing data

    @Test func noTimetableMeansNoETA() throws {
        let demoRoute = try GraphRoutePlanner().route(from: "kashmere-gate", to: "rajiv-chowk", in: DemoNetworkData.network)
        let plan = JourneyTimingEngine(timetable: nil).plan(route: demoRoute, departure: .now)
        #expect(plan.basis == .unavailable)
        #expect(!plan.hasETA)
        #expect(plan.milestones.isEmpty)
        #expect(plan.note?.contains("no timetable") == true)
    }

    @Test func stationsOutsideTheTimetableMeanNoETA() throws {
        // Demo station IDs don't exist in the GTFS timetable.
        let demoRoute = try GraphRoutePlanner().route(from: "kashmere-gate", to: "rajiv-chowk", in: DemoNetworkData.network)
        let plan = engine.plan(route: demoRoute, departure: delhi(2025, 3, 3, 9, 0))
        #expect(plan.basis == .unavailable)
        #expect(plan.estimatedArrival == nil)
    }

    // MARK: Recalculation from the middle of a route

    @Test func recalculatingFromAStopKeepsRouteIndices() throws {
        let r = try route("Tis Hazari", "Chandni Chowk")
        let kashmereGate = try #require(r.stops.firstIndex { $0.station.name == "Kashmere Gate" })
        let plan = engine.plan(route: r, fromStopIndex: kashmereGate, departure: delhi(2025, 3, 3, 9, 6))
        #expect(plan.fromStopIndex == kashmereGate)
        #expect(plan.changes.isEmpty)
        #expect(plan.milestones.map(\.stopIndex) == [r.stops.count - 1])
        #expect(plan.stopArrivals[0] == nil)
        #expect(plan.stopArrivals.last! != nil)
        #expect(engine.plan(route: r, fromStopIndex: r.stops.count - 1, departure: .now).basis == .unavailable)
    }

    @Test func routeSuffix() throws {
        let r = try route("Rithala", "Samaypur Badli")
        let interchange = r.interchanges[0].index
        let tail = try #require(r.suffix(from: interchange))
        #expect(tail.origin == r.stops[interchange].station)
        #expect(tail.destination == r.destination)
        #expect(tail.stops.count == r.stops.count - interchange)
        #expect(tail.lines.map(\.id) == ["pink", "yellow"])
        #expect(r.suffix(from: r.stops.count - 1) == nil)
        #expect(r.suffix(from: 0) == r)
    }
}

// MARK: - Snapshot and Live Activity content

@MainActor
struct JourneyTimingSnapshotTests {
    let data = GTFSFixture.data
    func id(_ name: String) -> Station.ID { GTFSFixture.stationID(named: name) }
    func delhi(_ h: Int, _ min: Int, _ s: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        return calendar.date(from: DateComponents(year: 2025, month: 3, day: 3, hour: h, minute: min, second: s))!
    }

    /// Rithala → Samaypur Badli, two changes, planned at 18:00 on a weekday.
    func journey() throws -> JourneyProgress {
        let r = try GraphRoutePlanner().route(from: id("Rithala"), to: id("Samaypur Badli"), in: data.network)
        let plan = JourneyTimingEngine(timetable: data.timetable).plan(route: r, departure: delhi(18, 0), now: delhi(17, 59))
        return JourneyProgress(route: r, isDemo: false, timing: plan, startedAt: delhi(17, 59))
    }

    @Test func nextInterchangeIsPrioritisedThenDestination() throws {
        var j = try journey()
        let plan = try #require(j.timing)
        let first = plan.changes[0], second = plan.changes[1]

        var snapshot = try #require(j.timingSnapshot(at: delhi(18, 1)))
        #expect(snapshot.next == first)
        #expect(snapshot.laterChanges == [second])
        #expect(snapshot.reliability == .onPlan)

        // Even with the same plan (before any re-plan), confirmed milestones drop out.
        j.confirmArrival(atStopIndex: first.stopIndex, at: first.arrival)
        snapshot = try #require(j.timingSnapshot(at: first.arrival))
        #expect(snapshot.next == second)
        #expect(snapshot.laterChanges.isEmpty)

        j.confirmArrival(atStopIndex: second.stopIndex, at: second.arrival)
        snapshot = try #require(j.timingSnapshot(at: second.arrival))
        #expect(snapshot.next?.kind == .destination)
        #expect(snapshot.next == snapshot.destination)
    }

    @Test func clockAloneNeverMovesTheJourney() throws {
        let j = try journey()
        let plan = try #require(j.timing)
        let first = plan.changes[0]
        // Two minutes after the expected change time: still "next", still on plan (within tolerance).
        var snapshot = try #require(j.timingSnapshot(at: first.arrival.addingTimeInterval(120)))
        #expect(snapshot.next == first)
        #expect(snapshot.reliability == .onPlan)
        #expect(snapshot.secondsToNext == first.secondsFromCheckpoint) // durations don't tick down
        // Well past it without a confirmation: same milestone, flagged as out of date.
        snapshot = try #require(j.timingSnapshot(at: first.arrival.addingTimeInterval(600)))
        #expect(snapshot.next == first)
        #expect(snapshot.reliability == .overdue(stopIndex: first.stopIndex, since: first.arrival))
        #expect(snapshot.secondsToNext == first.secondsFromCheckpoint)
        #expect(j.currentStopIndex == 0)
    }

    @Test func approximatePlansAreLabelledApproximate() throws {
        let r = try GraphRoutePlanner().route(from: id("Tis Hazari"), to: id("Chandni Chowk"), in: data.network)
        let sunday = Calendar(identifier: .gregorian).date(byAdding: .day, value: -1, to: delhi(10, 0))!
        let plan = JourneyTimingEngine(timetable: data.timetable).plan(route: r, departure: sunday, now: sunday)
        let j = JourneyProgress(route: r, isDemo: false, timing: plan)
        #expect(j.timingSnapshot(at: sunday)?.reliability == .approximate)
        let eta = try #require(j.etaContent(now: sunday))
        #expect(eta.isApproximate)
        #expect(eta.excludesWaiting)
        #expect(eta.basisLabel == "Approximate")
    }

    @Test func staleDateFollowsNextMilestone() throws {
        let j = try journey()
        let plan = try #require(j.timing)
        #expect(j.activityStaleDate == plan.checkpointTime.addingTimeInterval(TimeInterval(plan.changes[0].secondsFromCheckpoint) + 180))
    }

    // MARK: Activity content for each state

    @Test func contentWithAChangeAhead() throws {
        let j = try journey()
        let plan = try #require(j.timing)
        let eta = try #require(j.activityState(tracking: nil, now: delhi(18, 1)).eta)
        #expect(eta.basisLabel == "Scheduled")
        #expect(!eta.isApproximate)
        #expect(eta.nextChange?.stationName == "Netaji Subash Place")
        #expect(eta.nextChange?.toLineName == "Pink Line")
        #expect(eta.primaryTitle == "Change at Netaji Subash Place")
        #expect(eta.laterChanges == 1)
        #expect(eta.secondsToDestination == plan.totalSeconds)
        #expect(eta.nextChange?.secondsFromCheckpoint == plan.changes[0].secondsFromCheckpoint)
        #expect(eta.checkpointName == "Rithala")
        #expect(eta.primaryStopIndex == plan.changes[0].stopIndex)
        #expect(!eta.mayBeOutOfDate)
    }

    @Test func contentAfterTheFinalChangePromotesDestination() throws {
        var j = try journey()
        let last = try #require(j.timing?.changes.last)
        j.confirmArrival(atStopIndex: last.stopIndex, at: last.arrival)
        let eta = try #require(j.activityState(tracking: nil, now: last.arrival).eta)
        #expect(eta.nextChange == nil)
        #expect(eta.primaryTitle == nil)
        #expect(eta.primarySeconds == eta.secondsToDestination)
        #expect(eta.primaryStopIndex == nil)
    }

    @Test func contentWhenOverdue() throws {
        let j = try journey()
        let first = try #require(j.timing?.changes.first)
        #expect(j.activityState(tracking: nil, now: first.arrival.addingTimeInterval(600)).eta?.mayBeOutOfDate == true)
    }

    @Test func contentWithoutETAOrAfterArrival() throws {
        var j = try journey()
        j.setTiming(.unavailable(reason: "x", choice: .automatic, requestedDeparture: .now, stopCount: j.route.stops.count, fromStopIndex: 0, now: .now))
        #expect(j.activityState.eta == nil) // falls back to the station layout

        var done = try journey()
        done.confirmArrival(atStopIndex: done.route.stops.count - 1)
        #expect(done.activityState.eta == nil)
    }

    @Test func contentFromOlderBuildsStillDecodes() throws {
        // Previous builds used a `timing` key with absolute dates; it's ignored, not fatal.
        let legacy = """
        {"currentStationName":"Green Park","nextStationName":"AIIMS","remainingStops":11,"lineName":"Yellow Line",
         "lineShortName":"Yellow","lineColorHex":"#F2C200","progress":0.08,"hasArrived":false,
         "timing":{"basisLabel":"Scheduled","isApproximate":false,"destinationArrival":0,"laterChanges":0,"mayBeOutOfDate":false}}
        """
        let state = try JSONDecoder().decode(MetroJourneyAttributes.ContentState.self, from: Data(legacy.utf8))
        #expect(state.eta == nil)
    }

    @Test func journeySavedBeforeTimingExistedStillLoads() throws {
        var j = try journey()
        j.setTiming(nil)
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(j)) as! [String: Any]
        json.removeValue(forKey: "timing")
        json.removeValue(forKey: "initialTiming")
        let decoded = try JSONDecoder().decode(JourneyProgress.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(decoded.timing == nil)
        #expect(decoded.id == j.id)
    }
}
