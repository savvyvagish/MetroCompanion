//
//  GTFSLoadingTests.swift
//  MetroCompanionTests
//

import Foundation
import Testing
@testable import MetroCompanion

@MainActor
struct GTFSLoadingTests {
    static let allFiles = ["agency.txt", "calendar.txt", "routes.txt", "shapes.txt", "stop_times.txt", "stops.txt", "trips.txt"]

    @Test(.enabled(if: GTFSFixture.isHostedInApp, "Only meaningful when hosted in the built app"))
    func allSevenFilesAreInTheAppBundle() throws {
        let directory = try #require(Bundle.main.url(forResource: "GTFS", withExtension: nil))
        for file in Self.allFiles {
            let url = directory.appendingPathComponent(file)
            #expect(FileManager.default.isReadableFile(atPath: url.path), "\(file) missing from app bundle")
        }
    }

    @Test func parsesTheRealDMRCFeed() {
        let feed = GTFSFixture.feed
        // Counts match an independent parse of the raw files with Python's csv module.
        #expect(feed.agencies.count == 1)
        #expect(feed.stops.count == 262)
        #expect(feed.routes.count == 36)
        #expect(feed.trips.count == 5438)
        #expect(feed.stopTimes.count == 128_434)
        #expect(feed.calendars.count == 3)
        #expect(Set(feed.shapePoints.map(\.shapeID)).count == 36)
        #expect(feed.shapePoints.count == 6643)
        #expect(!feed.parseIssues.contains { $0.severity >= .warning })
        #expect(feed.timeZone.identifier == "Asia/Kolkata")
    }

    @Test func decodesTypedFieldsFromRealRows() throws {
        let feed = GTFSFixture.feed
        let stop = try #require(feed.stops.first { $0.id == "1" })
        #expect(stop.name == "Dilshad Garden")
        #expect(abs(stop.latitude - 28.675991) < 1e-9)
        #expect(stop.parentStation == nil && stop.locationType == 0)

        let route = try #require(feed.routes.first { $0.id == "2" })
        #expect(route.shortName == "Y_HS")
        #expect(route.longName == "YELLOW_Huda City Centre to Samaypur Badli")
        #expect(route.color == nil)

        let weekday = try #require(feed.calendars.first { $0.serviceID == "weekday" })
        #expect(weekday.weekdays == [true, true, true, true, true, false, false])
        #expect(weekday.endDate == GTFSDate(year: 2025, month: 12, day: 31))

        // Times past midnight are kept as > 24h.
        #expect(feed.stopTimes.contains { $0.departure == GTFSTime("25:13:21") })
    }

    @Test func timeAndDateParsing() {
        #expect(GTFSTime("25:13:21")?.secondsSinceMidnight == 25 * 3600 + 13 * 60 + 21)
        #expect(GTFSTime("5:28:08")?.secondsSinceMidnight == 5 * 3600 + 28 * 60 + 8)
        #expect(GTFSTime("25:13:21")?.clockText == "01:13")
        #expect(GTFSTime("08:61:00") == nil)
        #expect(GTFSTime("8am") == nil)
        #expect(GTFSDate("20251231") == GTFSDate(year: 2025, month: 12, day: 31))
        #expect(GTFSDate("2025-12-31") == nil)
        #expect(GTFSDate(year: 2026, month: 10, day: 24).isoWeekday == 6) // Saturday
        #expect(GTFSDate(year: 2025, month: 3, day: 3).isoWeekday == 1)   // Monday
        #expect(GTFSDate(year: 2025, month: 3, day: 1).adding(days: -1) == GTFSDate(year: 2025, month: 2, day: 28))
    }

    @Test func malformedRowsAreSkippedAndReported() throws {
        let directory = try GTFSFixture.makeFeed(GTFSFixture.miniFeed)
        let feed = try GTFSFeedLoader.load(from: directory)
        #expect(feed.stops.count == 6)
        #expect(feed.stops.first { $0.id == "B" }?.name == "Bravo, Central")
        #expect(feed.stopTimes.count == 5) // two "bad" rows skipped
        #expect(feed.parseIssues.contains { $0.file == "stop_times.txt" && $0.line == 7 && $0.message.contains("unparseable time") })
        #expect(feed.parseIssues.contains { $0.file == "stop_times.txt" && $0.line == 8 && $0.message.contains("expected 5 fields") })
        #expect(feed.parseIssues.contains { $0.file == "shapes.txt" && $0.severity == .info })
    }

    @Test func missingRequiredFileOrColumnThrows() throws {
        var files = GTFSFixture.miniFeed
        files["stop_times.txt"] = nil
        #expect(throws: GTFSLoadError.missingRequiredFile("stop_times.txt")) {
            try GTFSFeedLoader.load(from: try GTFSFixture.makeFeed(files))
        }
        files = GTFSFixture.miniFeed
        files["trips.txt"] = "route_id,trip_id\nR1,t1\n"
        #expect(throws: GTFSLoadError.missingRequiredColumn(file: "trips.txt", column: "service_id")) {
            try GTFSFeedLoader.load(from: try GTFSFixture.makeFeed(files))
        }
        #expect(throws: GTFSLoadError.directoryNotFound("/nonexistent-gtfs")) {
            try GTFSFeedLoader.load(from: URL(fileURLWithPath: "/nonexistent-gtfs"))
        }
    }

    @Test func platformsWithParentStationCollapseIntoOneStation() throws {
        let feed = try GTFSFeedLoader.load(from: try GTFSFixture.makeFeed(GTFSFixture.miniFeed))
        let built = GTFSNetworkBuilder().build(from: feed)
        #expect(built.stationIDForStop["A1"] == "A")
        #expect(built.stationIDForStop["A2"] == "A")
        let alpha = try #require(built.network.station("A"))
        #expect(alpha.name == "Alpha")
        #expect(alpha.lineIDs == ["blue", "red"])
        #expect(built.network.station("A1") == nil)
    }

    @Test func diagnosticsSummary() {
        let diagnostics = GTFSFixture.data.diagnostics!
        print("GTFS diagnostics\n" + diagnostics.summary)

        #expect(diagnostics.stopCount == 262)
        #expect(diagnostics.stationCount == 262)
        #expect(diagnostics.routeCount == 36)
        #expect(diagnostics.lineCount == 11)
        #expect(diagnostics.tripCount == 5438)
        #expect(diagnostics.stopTimeCount == 128_434)
        #expect(diagnostics.serviceCount == 3)
        #expect(diagnostics.shapeCount == 36)
        #expect(!diagnostics.issues.contains { $0.severity == .error })

        let messages = diagnostics.issues.map(\.message)
        #expect(messages.contains { $0.contains("calendar ended on 2025-12-31") })
        #expect(messages.contains { $0.contains("service “sunday” has no trips") })
        #expect(messages.contains { $0.contains("service “saturday” has 59 trips on only 1 of 36 routes") })
        #expect(messages.contains { $0.contains("Bhikaji Cama Place, Sarojini Nagar") })
        #expect(messages.contains { $0.contains("inferred walking transfer Noida Sec-52 ↔ Noida Sector 51") })
        #expect(messages.contains { $0.contains("route 2 (YELLOW_Huda City Centre to Samaypur Badli) has “weekday” trips starting only 18:") })
        #expect(messages.contains { $0.contains("route 19 (RED_Shaheed Sthal (New Bus Adda) to Rithala) has no “weekday” trips") })
    }
}
