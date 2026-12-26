//
//  GTFSFeed.swift
//  MetroCompanion
//

import Foundation

/// A problem found while loading or validating a GTFS feed.
nonisolated struct GTFSIssue: Hashable, Sendable, CustomStringConvertible {
    enum Severity: String, Sendable, Comparable {
        case info, warning, error
        static func < (lhs: Severity, rhs: Severity) -> Bool {
            [.info, .warning, .error].firstIndex(of: lhs)! < [.info, .warning, .error].firstIndex(of: rhs)!
        }
    }

    let severity: Severity
    let file: String?
    let line: Int?
    let message: String

    init(_ severity: Severity, file: String? = nil, line: Int? = nil, _ message: String) {
        self.severity = severity
        self.file = file
        self.line = line
        self.message = message
    }

    var description: String {
        let location = [file, line.map { "line \($0)" }].compactMap { $0 }.joined(separator: " ")
        return "[\(severity.rawValue)] " + (location.isEmpty ? "" : "\(location): ") + message
    }
}

/// All parsed GTFS tables plus the issues found while parsing them.
nonisolated struct GTFSFeed: Sendable {
    var agencies: [GTFSAgency] = []
    var stops: [GTFSStop] = []
    var routes: [GTFSRoute] = []
    var trips: [GTFSTrip] = []
    var calendars: [GTFSCalendar] = []
    var stopTimes: [GTFSStopTime] = []
    var shapePoints: [GTFSShapePoint] = []
    /// From feed_info.txt, when the feed includes it. The DMRC feed does not.
    var feedInfo: GTFSFeedInfo?
    var parseIssues: [GTFSIssue] = []

    var timeZone: TimeZone {
        agencies.lazy.compactMap { TimeZone(identifier: $0.timezone) }.first ?? TimeZone(identifier: "Asia/Kolkata")!
    }
}

nonisolated enum GTFSLoadError: Error, Equatable, LocalizedError {
    case directoryNotFound(String)
    case missingRequiredFile(String)
    case missingRequiredColumn(file: String, column: String)
    case unreadable(file: String, reason: String)

    var errorDescription: String? {
        switch self {
        case .directoryNotFound(let path): "GTFS folder not found at \(path)."
        case .missingRequiredFile(let file): "Required GTFS file \(file) is missing."
        case .missingRequiredColumn(let file, let column): "\(file) has no \(column) column."
        case .unreadable(let file, let reason): "\(file) couldn't be read: \(reason)"
        }
    }
}

/// Reads a GTFS directory into a `GTFSFeed`.
///
/// Required: stops, routes, trips, stop_times. Optional: agency, calendar, shapes.
/// Rows that can't be decoded are skipped and reported; missing required
/// files or columns throw.
nonisolated enum GTFSFeedLoader {
    static let requiredFiles = ["stops.txt", "routes.txt", "trips.txt", "stop_times.txt"]
    static let optionalFiles = ["agency.txt", "calendar.txt", "shapes.txt", "feed_info.txt"]

    static func load(from directory: URL) throws(GTFSLoadError) -> GTFSFeed {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw .directoryNotFound(directory.path)
        }

        var feed = GTFSFeed()
        func table(_ name: String, required: Bool) throws(GTFSLoadError) -> GTFSTableReader? {
            let url = directory.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: url.path) else {
                if required { throw .missingRequiredFile(name) }
                feed.parseIssues.append(GTFSIssue(.info, file: name, name == "feed_info.txt"
                    ? "not included, so the feed's publication date and version are unknown"
                    : "optional file not present"))
                return nil
            }
            let data: Data
            do { data = try Data(contentsOf: url, options: .mappedIfSafe) } catch {
                throw .unreadable(file: name, reason: error.localizedDescription)
            }
            let csv = CSVParser.parse(data)
            feed.parseIssues += csv.issues.map { GTFSIssue($0.kind == .emptyHeader ? .error : .warning, file: name, line: $0.line, $0.description) }
            return GTFSTableReader(file: name, table: csv)
        }

        if let reader = try table("agency.txt", required: false) {
            feed.agencies = try reader.decode(into: &feed.parseIssues) { row throws(GTFSRowError) in
                GTFSAgency(id: row.optional("agency_id"), name: try row.required("agency_name"),
                           url: row.optional("agency_url") ?? "", timezone: try row.required("agency_timezone"))
            }
        }
        feed.stops = try table("stops.txt", required: true)!.decode(into: &feed.parseIssues, requiredColumns: ["stop_id", "stop_name"]) { row throws(GTFSRowError) in
            GTFSStop(
                id: try row.required("stop_id"),
                code: row.optional("stop_code"),
                name: try row.required("stop_name"),
                latitude: try row.requiredDouble("stop_lat"),
                longitude: try row.requiredDouble("stop_lon"),
                locationType: try row.optionalInt("location_type") ?? 0,
                parentStation: row.optional("parent_station")
            )
        }
        feed.routes = try table("routes.txt", required: true)!.decode(into: &feed.parseIssues, requiredColumns: ["route_id", "route_type"]) { row throws(GTFSRowError) in
            let short = row.optional("route_short_name") ?? ""
            let long = row.optional("route_long_name") ?? ""
            guard !(short.isEmpty && long.isEmpty) else { throw .invalid("route has neither short nor long name") }
            return GTFSRoute(id: try row.required("route_id"), agencyID: row.optional("agency_id"), shortName: short,
                             longName: long, type: try row.requiredInt("route_type"), color: row.optional("route_color"))
        }
        feed.trips = try table("trips.txt", required: true)!.decode(into: &feed.parseIssues, requiredColumns: ["route_id", "service_id", "trip_id"]) { row throws(GTFSRowError) in
            GTFSTrip(id: try row.required("trip_id"), routeID: try row.required("route_id"), serviceID: try row.required("service_id"),
                     headsign: row.optional("trip_headsign"), directionID: try row.optionalInt("direction_id"), shapeID: row.optional("shape_id"))
        }
        if let reader = try table("calendar.txt", required: false) {
            let days = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]
            feed.calendars = try reader.decode(into: &feed.parseIssues, requiredColumns: ["service_id", "start_date", "end_date"] + days) { row throws(GTFSRowError) in
                let weekdays = try days.map { day throws(GTFSRowError) in
                    switch try row.requiredInt(day) {
                    case 0: false
                    case 1: true
                    default: throw .invalid("\(day) must be 0 or 1")
                    }
                }
                return GTFSCalendar(serviceID: try row.required("service_id"), weekdays: weekdays,
                                    startDate: try row.requiredDate("start_date"), endDate: try row.requiredDate("end_date"))
            }
        }
        feed.stopTimes = try table("stop_times.txt", required: true)!.decode(
            into: &feed.parseIssues,
            requiredColumns: ["trip_id", "stop_id", "stop_sequence", "arrival_time", "departure_time"]
        ) { row throws(GTFSRowError) in
            // GTFS allows one of the two times to be empty on non-timepoints; fall back to the other.
            let arrivalText = row.optional("arrival_time"), departureText = row.optional("departure_time")
            guard let arrivalSource = arrivalText ?? departureText, let departureSource = departureText ?? arrivalText else {
                throw .invalid("stop time has no arrival or departure time")
            }
            guard let arrival = GTFSTime(arrivalSource), let departure = GTFSTime(departureSource) else {
                throw .invalid("unparseable time '\(arrivalSource)' / '\(departureSource)'")
            }
            return GTFSStopTime(tripID: try row.required("trip_id"), arrival: arrival, departure: departure,
                                stopID: try row.required("stop_id"), sequence: try row.requiredInt("stop_sequence"),
                                pickupType: try row.optionalInt("pickup_type") ?? 0, dropOffType: try row.optionalInt("drop_off_type") ?? 0)
        }
        if let reader = try table("feed_info.txt", required: false) {
            feed.feedInfo = try reader.decode(into: &feed.parseIssues, requiredColumns: ["feed_publisher_name"]) { row throws(GTFSRowError) in
                GTFSFeedInfo(
                    publisherName: try row.required("feed_publisher_name"),
                    version: row.optional("feed_version"),
                    startDate: try row.optional("feed_start_date").map { text throws(GTFSRowError) in
                        guard let date = GTFSDate(text) else { throw .invalid("feed_start_date '\(text)' is not YYYYMMDD") }
                        return date
                    },
                    endDate: try row.optional("feed_end_date").map { text throws(GTFSRowError) in
                        guard let date = GTFSDate(text) else { throw .invalid("feed_end_date '\(text)' is not YYYYMMDD") }
                        return date
                    }
                )
            }.first
        }
        if let reader = try table("shapes.txt", required: false) {
            feed.shapePoints = try reader.decode(into: &feed.parseIssues, requiredColumns: ["shape_id", "shape_pt_lat", "shape_pt_lon", "shape_pt_sequence"]) { row throws(GTFSRowError) in
                GTFSShapePoint(shapeID: try row.required("shape_id"), latitude: try row.requiredDouble("shape_pt_lat"),
                               longitude: try row.requiredDouble("shape_pt_lon"), sequence: try row.requiredInt("shape_pt_sequence"),
                               distanceTraveled: try row.optionalDouble("shape_dist_traveled"))
            }
        }
        return feed
    }
}

// MARK: - Row access

nonisolated enum GTFSRowError: Error {
    case missing(String)
    case invalid(String)
}

/// Column-name based access to one CSV row.
nonisolated struct GTFSRow {
    let fields: [String]
    let columns: [String: Int]

    /// Trimmed value, or `nil` if the column is absent or empty.
    func optional(_ column: String) -> String? {
        guard let index = columns[column] else { return nil }
        let value = fields[index].trimmingCharacters(in: .whitespaces)
        return value.isEmpty ? nil : value
    }

    func required(_ column: String) throws(GTFSRowError) -> String {
        guard let value = optional(column) else { throw .missing(column) }
        return value
    }

    func requiredInt(_ column: String) throws(GTFSRowError) -> Int {
        let text = try required(column)
        guard let value = Int(text) else { throw .invalid("\(column) '\(text)' is not an integer") }
        return value
    }

    func optionalInt(_ column: String) throws(GTFSRowError) -> Int? {
        guard let text = optional(column) else { return nil }
        guard let value = Int(text) else { throw .invalid("\(column) '\(text)' is not an integer") }
        return value
    }

    func requiredDouble(_ column: String) throws(GTFSRowError) -> Double {
        let text = try required(column)
        guard let value = Double(text), value.isFinite else { throw .invalid("\(column) '\(text)' is not a number") }
        return value
    }

    func optionalDouble(_ column: String) throws(GTFSRowError) -> Double? {
        guard let text = optional(column) else { return nil }
        guard let value = Double(text), value.isFinite else { throw .invalid("\(column) '\(text)' is not a number") }
        return value
    }

    func requiredDate(_ column: String) throws(GTFSRowError) -> GTFSDate {
        let text = try required(column)
        guard let value = GTFSDate(text) else { throw .invalid("\(column) '\(text)' is not YYYYMMDD") }
        return value
    }
}

nonisolated struct GTFSTableReader {
    let file: String
    let table: CSVTable

    func decode<T>(
        into issues: inout [GTFSIssue],
        requiredColumns: [String] = [],
        _ make: (GTFSRow) throws(GTFSRowError) -> T
    ) throws(GTFSLoadError) -> [T] {
        for column in requiredColumns where table.columnIndex(column) == nil {
            throw .missingRequiredColumn(file: file, column: column)
        }
        var columns: [String: Int] = [:]
        for (index, name) in table.header.enumerated() where columns[name] == nil { columns[name] = index }

        var result: [T] = []
        result.reserveCapacity(table.rows.count)
        var skipped = 0
        for row in table.rows {
            do {
                result.append(try make(GTFSRow(fields: row.fields, columns: columns)))
            } catch {
                skipped += 1
                // Cap per-file detail so one systematically bad column doesn't flood diagnostics.
                if skipped <= 20 {
                    let reason = switch error {
                    case .missing(let column): "missing \(column)"
                    case .invalid(let message): message
                    }
                    issues.append(GTFSIssue(.warning, file: file, line: row.line, "row skipped: \(reason)"))
                }
            }
        }
        if skipped > 20 {
            issues.append(GTFSIssue(.warning, file: file, "\(skipped - 20) more rows skipped"))
        }
        return result
    }
}
