//
//  GTFSIntegrationTests.swift
//  MetroCompanionTests
//

import Foundation
import Testing
@testable import MetroCompanion

@MainActor
struct GTFSIntegrationTests {
    func id(_ name: String) -> Station.ID { GTFSFixture.stationID(named: name) }

    // MARK: Freshness

    @Test func realFeedFreshnessComesFromCalendarAndIsExpired() throws {
        let freshness = try #require(GTFSFixture.data.freshness)
        #expect(freshness.status == .expired)
        #expect(freshness.validitySource == .calendar)
        #expect(freshness.validFrom == GTFSDate(year: 2019, month: 1, day: 1))
        #expect(freshness.validUntil == GTFSDate(year: 2025, month: 12, day: 31))
        // The DMRC feed has no feed_info.txt, so no version or publication date is claimed.
        #expect(freshness.version == nil)
        #expect(freshness.versionText == "Not stated in the data")
        #expect(freshness.summary == "Valid until 31 Dec 2025 · expired")
        #expect(GTFSFixture.feed.parseIssues.contains { $0.file == "feed_info.txt" && $0.message.contains("publication date") })
    }

    @Test func feedInfoTakesPrecedenceWhenPresent() throws {
        var files = GTFSFixture.miniFeed
        files["feed_info.txt"] = "feed_publisher_name,feed_publisher_url,feed_lang,feed_version,feed_start_date,feed_end_date\nTest Metro,https://example.com,en,2026.10,20260101,20271231\n"
        let feed = try GTFSFeedLoader.load(from: try GTFSFixture.makeFeed(files))
        let info = try #require(feed.feedInfo)
        #expect(info.version == "2026.10")

        let freshness = TimetableFreshness(feed: feed, today: GTFSDate(year: 2026, month: 10, day: 25))
        #expect(freshness.validitySource == .feedInfo)
        #expect(freshness.status == .current)
        #expect(freshness.version == "2026.10")
        #expect(freshness.summary == "Valid until 31 Dec 2027")

        #expect(TimetableFreshness(feed: feed, today: GTFSDate(year: 2025, month: 6, day: 1)).status == .notYetValid)
    }

    @Test func malformedFeedInfoDateIsReportedNotTrusted() throws {
        var files = GTFSFixture.miniFeed
        files["feed_info.txt"] = "feed_publisher_name,feed_end_date\nTest Metro,31-12-2027\n"
        let feed = try GTFSFeedLoader.load(from: try GTFSFixture.makeFeed(files))
        #expect(feed.feedInfo == nil)
        #expect(feed.parseIssues.contains { $0.file == "feed_info.txt" && $0.message.contains("not YYYYMMDD") })
        // Falls back to calendar.txt rather than inventing dates.
        #expect(TimetableFreshness(feed: feed, today: GTFSDate(year: 2026, month: 1, day: 1)).validitySource == .calendar)
    }

    // MARK: Station identity and aliases

    @Test func similarlyNamedStationsAreNotMerged() {
        // Distinct stop_ids 135 m apart, both on the Rapid Metro loop.
        let plain = id("Sikanderpur"), rapid = id("Sikanderpur (Rapid Metro)")
        #expect(plain != rapid)
        let network = GTFSFixture.data.network
        #expect(network.station(plain)?.lineIDs == ["rapid", "yellow"])
        #expect(network.station(rapid)?.lineIDs == ["rapid"])
        // Search returns both, the exact name first.
        #expect(GTFSFixture.data.searchIndex.search("sikanderpur").map(\.name) == ["Sikanderpur", "Sikanderpur (Rapid Metro)"])
    }

    @Test func sameNameWithoutParentStationStaysSeparate() throws {
        var files = GTFSFixture.miniFeed
        files["stops.txt"] = files["stops.txt"]! + "E,Charlie,28.70,77.30,,\n"
        files["stop_times.txt"] = files["stop_times.txt"]! + "t2,08:20:00,08:20:30,E,2\n"
        let feed = try GTFSFeedLoader.load(from: try GTFSFixture.makeFeed(files))
        let built = GTFSNetworkBuilder().build(from: feed)
        let charlies = built.network.stations.filter { $0.name == "Charlie" }
        #expect(charlies.count == 2)
        #expect(Set(charlies.map(\.id)) == ["C", "E"])
    }

    // MARK: Live Activity from a real route

    @Test func liveActivityShowsTheChosenGTFSRoute() throws {
        let route = try GraphRoutePlanner().route(from: id("Tis Hazari"), to: id("Chandni Chowk"), in: GTFSFixture.data.network)
        var journey = JourneyProgress(route: route, isDemo: true)

        let attributes = journey.activityAttributes
        #expect(attributes.originName == "Tis Hazari")
        #expect(attributes.destinationName == "Chandni Chowk")

        var state = journey.activityState
        #expect(state.currentStationName == "Tis Hazari")
        #expect(state.lineName == "Red Line")
        #expect(state.secondaryLine == "Next · Kashmere Gate · change")
        #expect(state.remainingStops == 2)

        journey.confirmArrivalAtNextStop()
        state = journey.activityState
        #expect(state.currentStationName == "Kashmere Gate")
        #expect(state.lineName == "Yellow Line")
        #expect(state.secondaryLine == "Change here for Yellow Line")
    }
}
