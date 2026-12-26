//
//  GTFSTestSupport.swift
//  MetroCompanionTests
//

import Foundation
@testable import MetroCompanion

enum GTFSFixture {
    /// The app bundle's GTFS folder when tests run hosted in the app; otherwise
    /// the source folder (for command-line test runs outside Xcode).
    static var directory: URL {
        if let bundled = Bundle.main.url(forResource: "GTFS", withExtension: nil) { return bundled }
        return URL(fileURLWithPath: #filePath).resolvingSymlinksInPath()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/GTFS")
    }

    /// True when running inside the built MetroCompanion app (Xcode test host).
    nonisolated static var isHostedInApp: Bool {
        Bundle.main.bundleIdentifier?.hasPrefix("com.vagishshandilya.MetroCompanion") == true
    }

    /// A fixed "today" after the DMRC calendar ends (2025-12-31), matching the real situation.
    static let today: Date = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        return calendar.date(from: DateComponents(year: 2026, month: 10, day: 24, hour: 12))!
    }()

    /// Parsed once and shared across tests; loading takes a moment.
    static let data: TransitData = try! GTFSNetworkProvider.load(directory: directory, today: today)
    static let feed: GTFSFeed = try! GTFSFeedLoader.load(from: directory)

    static func stationID(named name: String) -> Station.ID {
        guard let station = data.network.stations.first(where: { $0.name == name }) else {
            fatalError("No station named \(name) in the GTFS data")
        }
        return station.id
    }

    /// Writes a tiny GTFS feed to a temporary directory.
    static func makeFeed(_ files: [String: String]) throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("gtfs-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (name, contents) in files {
            try Data(contents.utf8).write(to: directory.appendingPathComponent(name))
        }
        return directory
    }

    static let miniFeed: [String: String] = [
        "agency.txt": "agency_id,agency_name,agency_url,agency_timezone\nT,Test Metro,https://example.com,Asia/Kolkata\n",
        "stops.txt": """
        stop_id,stop_name,stop_lat,stop_lon,location_type,parent_station
        A,Alpha,28.60,77.20,1,
        A1,Alpha Platform 1,28.60,77.20,0,A
        A2,Alpha Platform 2,28.60,77.20,0,A
        B,"Bravo, Central",28.61,77.21,,
        C,Charlie,28.62,77.22,,
        D,Delta,28.63,77.23,,

        """,
        "routes.txt": "route_id,route_short_name,route_long_name,route_type\nR1,R,RED_Alpha to Charlie,1\nB1,B,BLUE_Alpha to Delta,1\n",
        "trips.txt": "route_id,service_id,trip_id\nR1,wk,t1\nB1,wk,t2\nR1,wk,bad\n",
        "calendar.txt": "service_id,monday,tuesday,wednesday,thursday,friday,saturday,sunday,start_date,end_date\nwk,1,1,1,1,1,0,0,20250101,20251231\n",
        "stop_times.txt": """
        trip_id,arrival_time,departure_time,stop_id,stop_sequence
        t1,08:00:00,08:00:30,A1,0
        t1,08:03:00,08:03:30,B,1
        t1,08:06:00,08:06:30,C,2
        t2,08:10:00,08:10:30,A2,0
        t2,08:15:00,08:15:30,D,1
        bad,8am,08:00:00,A1,0
        bad,08:05:00,08:05:00,C

        """,
    ]
}
