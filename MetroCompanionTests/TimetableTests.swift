//
//  TimetableTests.swift
//  MetroCompanionTests
//

import Foundation
import Testing
@testable import MetroCompanion

@MainActor
struct TimetableTests {
    let timetable = GTFSFixture.data.timetable!
    var planner: TimetablePlanner { TimetablePlanner(timetable: timetable) }
    func id(_ name: String) -> Station.ID { GTFSFixture.stationID(named: name) }

    static let monday = GTFSDate(year: 2025, month: 3, day: 3)
    static let tuesday = GTFSDate(year: 2025, month: 3, day: 4)
    static let sunday = GTFSDate(year: 2025, month: 3, day: 2)
    static let today = GTFSDate(year: 2026, month: 10, day: 24)

    // MARK: Service calendars

    @Test func weekdayDateInsideCalendarUsesWeekdayService() {
        let resolution = timetable.resolve(.date(Self.monday))
        #expect(resolution.serviceIDs == ["weekday"])
        #expect(resolution.tripCount == 5379)
        #expect(resolution.note == nil)
    }

    @Test func dateAfterCalendarEndHasNoService() {
        let resolution = timetable.resolve(.date(Self.today))
        #expect(resolution.serviceIDs.isEmpty)
        #expect(resolution.tripCount == 0)
        #expect(resolution.note?.contains("ended on 2025-12-31") == true)
    }

    @Test func sundayServiceExistsButHasNoTrips() {
        let resolution = timetable.resolve(.date(Self.sunday))
        #expect(resolution.serviceIDs == ["sunday"])
        #expect(resolution.tripCount == 0)
        #expect(resolution.note?.contains("no trips") == true)
    }

    @Test func explicitPatternIgnoresCalendarDates() {
        let resolution = timetable.resolve(.pattern(serviceID: "weekday"))
        #expect(resolution.tripCount == 5379)
        #expect(resolution.note?.contains("not a specific date") == true)
    }

    // MARK: Scheduled journeys

    @Test func directScheduledJourneyMatchesStopTimes() throws {
        let journey = try planner.plan(from: id("Rithala"), to: id("Dilshad Garden"), day: .date(Self.monday), departingAt: GTFSTime("08:00:00")!)
        #expect(journey.rides.count == 1)
        #expect(journey.rides[0].lineID == "red")
        // Independently computed from stop_times.txt: first trip after 08:00 arrives 08:52:52.
        #expect(journey.departure == GTFSTime("08:03:02"))
        #expect(journey.arrival == GTFSTime("08:52:52"))
        #expect(journey.rides[0].stops.count == 21)
        #expect(journey.stationIDs.first == id("Rithala"))
        #expect(journey.stationIDs.last == id("Dilshad Garden"))
    }

    @Test func transferRespectsMinimumChangeTime() throws {
        let journey = try planner.plan(from: id("Tis Hazari"), to: id("Chandni Chowk"), day: .date(Self.monday), departingAt: GTFSTime("09:00:00")!)
        #expect(journey.rides.map(\.lineID) == ["red", "yellow"])
        let first = journey.rides[0], second = journey.rides[1]
        #expect(first.stops.last?.stationID == id("Kashmere Gate"))
        #expect(second.stops.first?.stationID == id("Kashmere Gate"))
        #expect(second.departure.secondsSinceMidnight - first.arrival.secondsSinceMidnight >= 180)
    }

    @Test func scheduledJourneyCanWalkToAquaLine() throws {
        let journey = try planner.plan(from: id("Rajiv Chowk"), to: id("Noida Sector 142"), day: .pattern(serviceID: "weekday"), departingAt: GTFSTime("10:00:00")!)
        let walks = journey.legs.compactMap { leg -> ScheduledJourney.Walk? in
            if case .walk(let walk) = leg { walk } else { nil }
        }
        #expect(walks.count == 1)
        #expect(walks.first?.fromStationID == id("Noida Sec-52"))
        #expect(journey.rides.last?.lineID == "aqua")
    }

    @Test func expiredCalendarMeansNoScheduledJourney() {
        #expect(throws: TimetablePlanner.PlanningError.self) {
            try planner.plan(from: id("Rithala"), to: id("Dilshad Garden"), day: .date(Self.today), departingAt: GTFSTime("08:00:00")!)
        }
        do {
            _ = try planner.plan(from: id("Rithala"), to: id("Dilshad Garden"), day: .date(Self.today), departingAt: GTFSTime("08:00:00")!)
        } catch {
            guard case .noService(let resolution) = error else { Issue.record("expected .noService, got \(error)"); return }
            #expect(resolution.note?.contains("ended on 2025-12-31") == true)
        }
    }

    @Test func afterMidnightUsesPreviousServiceDay() throws {
        // From stop_times.txt: Monday trip 1058 leaves Haiderpur Badli Mor 25:01:50, reaches Samaypur Badli 25:07:17.
        let journey = try planner.plan(from: id("Haiderpur Badli Mor"), to: id("Samaypur Badli"), day: .date(Self.tuesday), departingAt: GTFSTime("01:00:00")!)
        #expect(journey.usesPreviousServiceDay)
        #expect(journey.rides.map(\.tripID) == ["1058"])
        #expect(journey.arrival == GTFSTime("25:07:17"))
        #expect(journey.arrival.clockText == "01:07")
    }

    @Test func noJourneyLateAtNightWithoutPreviousDayService() {
        // Monday 02:00: Sunday (previous day) has no trips and Monday service hasn't started... until 04:45,
        // so a journey exists but departs in the morning.
        let journey = try? planner.plan(from: id("Rithala"), to: id("Dilshad Garden"), day: .date(Self.monday), departingAt: GTFSTime("02:00:00")!)
        #expect(journey.map { $0.departure.secondsSinceMidnight >= 4 * 3600 } == true)
    }

    @Test func waitsAtOriginRatherThanDetouring() throws {
        // Northbound Yellow trips to Samaypur Badli exist only after 18:00 on weekdays (route Y_HS).
        // The earliest arrival is fixed by that; the plan should leave late, not ride to a terminus and wait.
        let journey = try planner.plan(from: id("Rithala"), to: id("Samaypur Badli"), day: .pattern(serviceID: "weekday"), departingAt: GTFSTime("09:00:00")!)
        #expect(journey.arrival == GTFSTime("20:00:21"))
        #expect(!journey.stationIDs.contains(id("Huda City Centre")))
        #expect(journey.departure >= GTFSTime("18:00:00")!)
        for (a, b) in zip(journey.rides, journey.rides.dropFirst()) {
            #expect(a.tripID != b.tripID)
            #expect(a.lineID != b.lineID, "pointless change between two \(a.lineID) trains")
        }
    }

    // MARK: Typical ride time

    @Test func typicalDurationUsesScheduledRunTimes() throws {
        let route = try GraphRoutePlanner().route(from: id("Rithala"), to: id("Dilshad Garden"), in: GTFSFixture.data.network)
        let seconds = try #require(timetable.typicalDurationSeconds(for: route, transferSeconds: 180))
        // The scheduled 08:03 trip takes 49m50s; the typical value should be within a few minutes of that.
        #expect(abs(seconds - (49 * 60 + 50)) < 5 * 60)
    }
}
