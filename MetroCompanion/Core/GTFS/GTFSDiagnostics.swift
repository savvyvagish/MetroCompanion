//
//  GTFSDiagnostics.swift
//  MetroCompanion
//

import Foundation

/// Counts and issues for a loaded GTFS feed, for display and debugging.
nonisolated struct GTFSDiagnostics: Sendable {
    let agencyCount: Int
    let stopCount: Int
    let stationCount: Int
    let routeCount: Int
    let lineCount: Int
    let tripCount: Int
    let stopTimeCount: Int
    let serviceCount: Int
    let shapeCount: Int
    let shapePointCount: Int
    let connectionCount: Int
    let calendarRange: ClosedRange<GTFSDate>?
    let issues: [GTFSIssue]

    var summary: String {
        var lines = [
            "stops: \(stopCount) (\(stationCount) stations)",
            "routes: \(routeCount) (\(lineCount) lines)",
            "trips: \(tripCount)",
            "stop times: \(stopTimeCount) (\(connectionCount) timetable connections)",
            "services: \(serviceCount)",
            "shapes: \(shapeCount) (\(shapePointCount) points)",
            "calendar: " + (calendarRange.map { "\($0.lowerBound) to \($0.upperBound)" } ?? "none"),
            "issues: \(issues.filter { $0.severity == .error }.count) errors, \(issues.filter { $0.severity == .warning }.count) warnings, \(issues.filter { $0.severity == .info }.count) notes",
        ]
        lines += issues.sorted { $0.severity > $1.severity }.map { "  \($0)" }
        return lines.joined(separator: "\n")
    }
}

nonisolated enum GTFSValidator {
    /// Cross-file checks. `today` is used to flag an expired calendar.
    static func diagnostics(feed: GTFSFeed, built: GTFSNetworkBuilder.Result, timetable: Timetable, today: GTFSDate) -> GTFSDiagnostics {
        var issues = feed.parseIssues + built.issues

        func duplicates(_ ids: [String]) -> [String] {
            var seen = Set<String>(), dups = Set<String>()
            for id in ids where !seen.insert(id).inserted { dups.insert(id) }
            return dups.sorted()
        }
        for (file, ids) in [("stops.txt", feed.stops.map(\.id)), ("routes.txt", feed.routes.map(\.id)), ("trips.txt", feed.trips.map(\.id))] {
            let dups = duplicates(ids)
            if !dups.isEmpty { issues.append(GTFSIssue(.error, file: file, "duplicate IDs: \(dups.prefix(10).joined(separator: ", "))")) }
        }

        let routeIDs = Set(feed.routes.map(\.id)), stopIDs = Set(feed.stops.map(\.id))
        let calendarServices = Set(feed.calendars.map(\.serviceID))
        let shapeIDs = Set(feed.shapePoints.map(\.shapeID))
        let tripIDs = Set(feed.trips.map(\.id))

        let badRoute = feed.trips.filter { !routeIDs.contains($0.routeID) }.count
        if badRoute > 0 { issues.append(GTFSIssue(.error, file: "trips.txt", "\(badRoute) trips reference unknown route_id")) }
        if !calendarServices.isEmpty {
            let badService = feed.trips.filter { !calendarServices.contains($0.serviceID) }.count
            if badService > 0 { issues.append(GTFSIssue(.error, file: "trips.txt", "\(badService) trips reference a service_id missing from calendar.txt")) }
        }
        let badShape = feed.trips.filter { $0.shapeID != nil && !shapeIDs.contains($0.shapeID!) }.count
        if badShape > 0 { issues.append(GTFSIssue(.warning, file: "trips.txt", "\(badShape) trips reference unknown shape_id")) }
        let badTrip = feed.stopTimes.filter { !tripIDs.contains($0.tripID) }.count
        if badTrip > 0 { issues.append(GTFSIssue(.error, file: "stop_times.txt", "\(badTrip) stop times reference unknown trip_id")) }
        let badStop = feed.stopTimes.filter { !stopIDs.contains($0.stopID) }.count
        if badStop > 0 { issues.append(GTFSIssue(.error, file: "stop_times.txt", "\(badStop) stop times reference unknown stop_id")) }

        // Per-trip ordering checks.
        var timesByTrip: [String: [GTFSStopTime]] = [:]
        for stopTime in feed.stopTimes { timesByTrip[stopTime.tripID, default: []].append(stopTime) }
        let withoutTimes = feed.trips.filter { (timesByTrip[$0.id]?.count ?? 0) < 2 }.count
        if withoutTimes > 0 { issues.append(GTFSIssue(.warning, file: "trips.txt", "\(withoutTimes) trips have fewer than two stop times and are unusable")) }
        var duplicateSequence = 0, backwards = 0
        for times in timesByTrip.values {
            let sorted = times.sorted { $0.sequence < $1.sequence }
            if Set(sorted.map(\.sequence)).count != sorted.count { duplicateSequence += 1 }
            if zip(sorted, sorted.dropFirst()).contains(where: { $1.arrival < $0.departure }) || sorted.contains(where: { $0.departure < $0.arrival }) {
                backwards += 1
            }
        }
        if duplicateSequence > 0 { issues.append(GTFSIssue(.warning, file: "stop_times.txt", "\(duplicateSequence) trips repeat a stop_sequence")) }
        if backwards > 0 { issues.append(GTFSIssue(.warning, file: "stop_times.txt", "\(backwards) trips have times that go backwards (those hops are ignored)")) }
        let afterMidnight = feed.stopTimes.filter { $0.departure.secondsSinceMidnight >= 86_400 }.count
        if afterMidnight > 0 { issues.append(GTFSIssue(.info, file: "stop_times.txt", "\(afterMidnight) stop times are after 24:00 (service continuing past midnight)")) }

        // Calendar coverage.
        if let range = timetable.calendarRange, today > range.upperBound {
            issues.append(GTFSIssue(.warning, file: "calendar.txt", "calendar ended on \(range.upperBound); no service is scheduled for today (\(today)) or later"))
        }
        let routesByService = Dictionary(grouping: feed.trips, by: \.serviceID).mapValues { Set($0.map(\.routeID)).count }
        for service in feed.calendars.map(\.serviceID) {
            let trips = timetable.tripCountByService[service, default: 0]
            if trips == 0 {
                issues.append(GTFSIssue(.warning, file: "calendar.txt", "service “\(service)” has no trips"))
            } else if let routes = routesByService[service], routes * 4 < feed.routes.count {
                issues.append(GTFSIssue(.warning, file: "trips.txt", "service “\(service)” has \(trips) trips on only \(routes) of \(feed.routes.count) routes; its timetable looks incomplete"))
            }
        }

        issues += coverageGaps(feed: feed, built: built, timesByTrip: timesByTrip, routesByService: routesByService)

        // Stations sharing exact coordinates are likely data-entry errors.
        let byCoordinate = Dictionary(grouping: built.network.stations) { station in
            built.coordinates[station.id].map { "\($0.latitude),\($0.longitude)" } ?? station.id
        }
        for group in byCoordinate.values where group.count > 1 {
            issues.append(GTFSIssue(.warning, file: "stops.txt", "stations share identical coordinates: \(group.map(\.name).sorted().joined(separator: ", "))"))
        }
        let agencyIDs = Set(feed.agencies.compactMap(\.id))
        let unknownAgency = feed.routes.filter { $0.agencyID != nil && !agencyIDs.contains($0.agencyID!) }.count
        if unknownAgency > 0 { issues.append(GTFSIssue(.warning, file: "routes.txt", "\(unknownAgency) routes reference unknown agency_id")) }

        return GTFSDiagnostics(
            agencyCount: feed.agencies.count,
            stopCount: feed.stops.count,
            stationCount: built.network.stations.count,
            routeCount: feed.routes.count,
            lineCount: built.network.lines.count,
            tripCount: feed.trips.count,
            stopTimeCount: feed.stopTimes.count,
            serviceCount: Set(feed.calendars.map(\.serviceID)).union(feed.trips.map(\.serviceID)).count,
            shapeCount: shapeIDs.count,
            shapePointCount: feed.shapePoints.count,
            connectionCount: timetable.connections.count,
            calendarRange: timetable.calendarRange,
            issues: issues
        )
    }

    /// Flags routes (one line + branch + direction) whose service hours are much
    /// shorter than their line's, or that have no trips at all, within a service.
    /// These gaps make scheduled journeys wait for hours or fail.
    private static func coverageGaps(
        feed: GTFSFeed,
        built: GTFSNetworkBuilder.Result,
        timesByTrip: [String: [GTFSStopTime]],
        routesByService: [String: Int]
    ) -> [GTFSIssue] {
        var issues: [GTFSIssue] = []
        var firstDeparture: [String: Int] = [:]
        for (tripID, times) in timesByTrip {
            if let first = times.min(by: { $0.sequence < $1.sequence }) { firstDeparture[tripID] = first.departure.secondsSinceMidnight }
        }
        let routeNames = Dictionary(feed.routes.map { ($0.id, $0.longName.isEmpty ? $0.shortName : $0.longName) }, uniquingKeysWith: { a, _ in a })
        func clock(_ seconds: Int) -> String { GTFSTime(seconds: seconds).clockText }

        for (service, routeCount) in routesByService where routeCount * 4 >= feed.routes.count {
            var spans: [String: ClosedRange<Int>] = [:] // route → first..last trip start
            for trip in feed.trips where trip.serviceID == service {
                guard let start = firstDeparture[trip.id] else { continue }
                spans[trip.routeID] = spans[trip.routeID].map { min($0.lowerBound, start)...max($0.upperBound, start) } ?? start...start
            }
            var lineSpans: [MetroLine.ID: ClosedRange<Int>] = [:]
            for (routeID, span) in spans {
                guard let line = built.lineIDForRoute[routeID] else { continue }
                lineSpans[line] = lineSpans[line].map { min($0.lowerBound, span.lowerBound)...max($0.upperBound, span.upperBound) } ?? span
            }
            for route in feed.routes.sorted(by: { $0.id.localizedStandardCompare($1.id) == .orderedAscending }) {
                guard let line = built.lineIDForRoute[route.id], let lineSpan = lineSpans[line] else { continue }
                let name = routeNames[route.id] ?? route.id
                guard let span = spans[route.id] else {
                    issues.append(GTFSIssue(.warning, file: "trips.txt", "route \(route.id) (\(name)) has no “\(service)” trips"))
                    continue
                }
                let lineLength = lineSpan.upperBound - lineSpan.lowerBound
                if lineLength > 0, (span.upperBound - span.lowerBound) * 2 < lineLength {
                    issues.append(GTFSIssue(.warning, file: "trips.txt",
                        "route \(route.id) (\(name)) has “\(service)” trips starting only \(clock(span.lowerBound))–\(clock(span.upperBound)); the line runs \(clock(lineSpan.lowerBound))–\(clock(lineSpan.upperBound))"))
                }
            }
        }
        return issues
    }
}
