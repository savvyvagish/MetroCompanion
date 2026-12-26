//
//  GTFSNetworkBuilder.swift
//  MetroCompanion
//

import Foundation

/// Converts a `GTFSFeed` into the app's `MetroNetwork`.
///
/// - Stations: stops are grouped by `parent_station` when present, otherwise
///   each `stop_id` is a station. (In the DMRC feed every stop_id is already a
///   physical station shared by all lines and directions.)
/// - Lines: GTFS routes are per line + branch + direction. They are grouped
///   into one `MetroLine` per line family, derived from the `route_long_name`
///   prefix (e.g. `YELLOW_Huda City Centre to Samaypur Badli` → Yellow). Each
///   route's stop pattern becomes a `LineSequence`.
/// - Transfers: lines meeting at the same station need nothing extra. Walking
///   transfers between *different* stations are inferred only when they are
///   close together and share no line, and are flagged `isInferred`.
nonisolated struct GTFSNetworkBuilder {
    var inferWalkingTransfers = true
    var maxInferredTransferMeters = 300.0
    /// Walking speed used for inferred transfers, plus a fixed allowance for stairs/gates.
    var walkingMetersPerSecond = 1.0
    var transferAllowanceSeconds = 120

    struct Result: Sendable {
        let network: MetroNetwork
        /// GTFS stop_id → station ID in `network`.
        let stationIDForStop: [String: Station.ID]
        /// GTFS route_id → line ID in `network`.
        let lineIDForRoute: [String: MetroLine.ID]
        let coordinates: [Station.ID: (latitude: Double, longitude: Double)]
        let issues: [GTFSIssue]
    }

    func build(from feed: GTFSFeed) -> Result {
        var issues: [GTFSIssue] = []

        // Stations.
        let stopsByID = Dictionary(feed.stops.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var stationIDForStop: [String: Station.ID] = [:]
        var stationName: [Station.ID: String] = [:]
        var coordinates: [Station.ID: (latitude: Double, longitude: Double)] = [:]
        var stationOrder: [Station.ID] = []
        for stop in feed.stops where stop.locationType <= 1 {
            let stationID: Station.ID
            if stop.locationType == 0, let parent = stop.parentStation {
                guard stopsByID[parent] != nil else {
                    issues.append(GTFSIssue(.warning, file: "stops.txt", "stop \(stop.id) references unknown parent_station \(parent); treated as its own station"))
                    stationIDForStop[stop.id] = stop.id
                    continue
                }
                stationID = parent
            } else {
                stationID = stop.id
            }
            stationIDForStop[stop.id] = stationID
            if stationName[stationID] == nil {
                let source = stopsByID[stationID] ?? stop
                stationName[stationID] = source.name
                coordinates[stationID] = (source.latitude, source.longitude)
                stationOrder.append(stationID)
            }
        }
        for (stopID, stationID) in stationIDForStop where stationName[stationID] == nil {
            guard let stop = stopsByID[stopID] else { continue }
            stationName[stationID] = stop.name
            coordinates[stationID] = (stop.latitude, stop.longitude)
            stationOrder.append(stationID)
        }

        // Lines.
        var lineIDForRoute: [String: MetroLine.ID] = [:]
        var lines: [MetroLine.ID: MetroLine] = [:]
        var lineOrder: [MetroLine.ID] = []
        for route in feed.routes {
            let family = Self.lineFamily(of: route)
            let lineID = family.lowercased()
            lineIDForRoute[route.id] = lineID
            if lines[lineID] == nil {
                lines[lineID] = MetroLine(
                    id: lineID,
                    name: Self.displayName(forFamily: family),
                    shortName: Self.shortName(forFamily: family),
                    colorHex: route.color.map { "#" + $0 } ?? Self.colorHex(forFamily: family)
                )
                lineOrder.append(lineID)
            }
        }
        if feed.routes.allSatisfy({ $0.color == nil }) {
            issues.append(GTFSIssue(.info, file: "routes.txt", "route_color is empty for all routes; line colours are derived from line names"))
        }

        // One stop pattern per route (the most common, if trips differ).
        var stopTimesByTrip: [String: [GTFSStopTime]] = [:]
        for stopTime in feed.stopTimes { stopTimesByTrip[stopTime.tripID, default: []].append(stopTime) }
        var patternCounts: [String: [[Station.ID]: Int]] = [:]
        for trip in feed.trips {
            guard let times = stopTimesByTrip[trip.id] else { continue }
            var pattern: [Station.ID] = []
            for stopTime in times.sorted(by: { $0.sequence < $1.sequence }) {
                guard let stationID = stationIDForStop[stopTime.stopID] else { continue }
                // Consecutive platforms of one station collapse into a single stop.
                if pattern.last != stationID { pattern.append(stationID) }
            }
            if pattern.count >= 2 { patternCounts[trip.routeID, default: [:]][pattern, default: 0] += 1 }
        }
        var sequences: [LineSequence] = []
        var linesForStation: [Station.ID: [MetroLine.ID]] = [:]
        for route in feed.routes {
            guard let lineID = lineIDForRoute[route.id], let patterns = patternCounts[route.id] else { continue }
            for (pattern, _) in patterns.sorted(by: { $0.value > $1.value }) {
                sequences.append(LineSequence(lineID: lineID, stationIDs: pattern))
                for stationID in pattern where !(linesForStation[stationID]?.contains(lineID) ?? false) {
                    linesForStation[stationID, default: []].append(lineID)
                }
            }
        }

        let stations = stationOrder.compactMap { id -> Station? in
            guard let lineIDs = linesForStation[id] else { return nil } // not served by any trip
            return Station(id: id, name: stationName[id]!, lineIDs: lineIDs.sorted())
        }
        let unserved = stationOrder.count - stations.count
        if unserved > 0 {
            issues.append(GTFSIssue(.warning, file: "stops.txt", "\(unserved) stations aren't served by any trip and are hidden"))
        }

        // Inferred walking transfers.
        var transfers: [StationTransfer] = []
        if inferWalkingTransfers {
            for (i, a) in stations.enumerated() {
                for b in stations[(i + 1)...] where Set(a.lineIDs).isDisjoint(with: b.lineIDs) {
                    guard let ca = coordinates[a.id], let cb = coordinates[b.id] else { continue }
                    let meters = Self.distanceMeters(ca, cb)
                    guard meters <= maxInferredTransferMeters else { continue }
                    transfers.append(StationTransfer(
                        from: a.id, to: b.id,
                        distanceMeters: Int(meters.rounded()),
                        walkingSeconds: Int((meters / walkingMetersPerSecond).rounded(.up)) + transferAllowanceSeconds,
                        isInferred: true
                    ))
                    issues.append(GTFSIssue(.info, "inferred walking transfer \(a.name) ↔ \(b.name) (\(Int(meters.rounded())) m apart, different lines, no shared stop in the data)"))
                }
            }
        }

        let network = MetroNetwork(
            source: .official(publisher: feed.agencies.first?.name ?? "GTFS feed", version: Self.calendarRangeDescription(feed.calendars)),
            lines: lineOrder.compactMap { lines[$0] },
            stations: stations,
            sequences: sequences,
            transfers: transfers
        )
        return Result(network: network, stationIDForStop: stationIDForStop, lineIDForRoute: lineIDForRoute,
                      coordinates: coordinates, issues: issues)
    }

    // MARK: Line naming

    /// `YELLOW_Huda City Centre to Samaypur Badli` → `YELLOW`. Falls back to the short name, then the route ID.
    static func lineFamily(of route: GTFSRoute) -> String {
        if let underscore = route.longName.firstIndex(of: "_") {
            let prefix = route.longName[..<underscore].trimmingCharacters(in: .whitespaces)
            if !prefix.isEmpty { return prefix.uppercased() }
        }
        if !route.shortName.isEmpty { return route.shortName.uppercased() }
        return route.id
    }

    static func displayName(forFamily family: String) -> String {
        "\(shortName(forFamily: family)) Line"
    }

    static func shortName(forFamily family: String) -> String {
        family.split(separator: "/").map { $0.lowercased().capitalized }.joined(separator: "/")
    }

    /// Display colours for line names. Used only when routes.txt has no route_color.
    static func colorHex(forFamily family: String) -> String {
        let palette: [(String, String)] = [
            ("MAGENTA", "#B0187D"), ("VIOLET", "#7B3F98"), ("YELLOW", "#F2C200"), ("ORANGE", "#E8731A"),
            ("PINK", "#E86FA8"), ("GREEN", "#2E9B47"), ("BLUE", "#1E63B5"), ("AQUA", "#1FB6C9"),
            ("GRAY", "#8A8D91"), ("GREY", "#8A8D91"), ("RED", "#D7263D"), ("RAPID", "#0F7F8C"),
        ]
        return palette.first { family.contains($0.0) }?.1 ?? "#6E6E73"
    }

    static func calendarRangeDescription(_ calendars: [GTFSCalendar]) -> String {
        guard let start = calendars.map(\.startDate).min(), let end = calendars.map(\.endDate).max() else {
            return "no service calendar"
        }
        return "timetable \(start) to \(end)"
    }

    static func distanceMeters(_ a: (latitude: Double, longitude: Double), _ b: (latitude: Double, longitude: Double)) -> Double {
        let radians = Double.pi / 180
        let dLat = (b.latitude - a.latitude) * radians, dLon = (b.longitude - a.longitude) * radians
        let h = sin(dLat / 2) * sin(dLat / 2) + cos(a.latitude * radians) * cos(b.latitude * radians) * sin(dLon / 2) * sin(dLon / 2)
        return 6_371_000 * 2 * asin(min(1, sqrt(h)))
    }
}
