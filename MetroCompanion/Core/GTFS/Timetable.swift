//
//  Timetable.swift
//  MetroCompanion
//
//  Static scheduled data from stop_times.txt, indexed for journey planning.
//  Everything derived here is a published timetable, never a live position.
//

import Foundation

/// Which timetable to use for a query.
nonisolated enum TimetableDay: Hashable, Sendable {
    /// Services active on this date according to calendar.txt.
    case date(GTFSDate)
    /// A named service pattern (e.g. "weekday"), regardless of calendar dates.
    case pattern(serviceID: String)
    /// The services that run on this date's weekday, ignoring the calendar's
    /// validity range. Used only when the calendar doesn't cover the date.
    case weekdayPattern(of: GTFSDate)
}

/// The services selected for a `TimetableDay`, with an explanation when there are none.
nonisolated struct ServiceResolution: Hashable, Sendable {
    let day: TimetableDay
    let serviceIDs: Set<String>
    let tripCount: Int
    /// Human-readable caveat, e.g. that the calendar has expired.
    let note: String?
}

nonisolated struct Timetable: Sendable {
    nonisolated struct Connection: Sendable {
        let fromStation: Int32
        let toStation: Int32
        let departure: Int32
        let arrival: Int32
        let trip: Int32
        /// Index of the departure stop within the trip's stop list.
        let position: Int32
    }

    nonisolated struct TripStop: Sendable {
        let station: Int32
        let arrival: Int32
        let departure: Int32
    }

    nonisolated struct Trip: Sendable {
        let id: String
        let routeID: String
        let lineID: MetroLine.ID
        let serviceID: String
        let stops: [TripStop]
    }

    let stationIDs: [Station.ID]
    let stationIndex: [Station.ID: Int]
    let trips: [Trip]
    /// Sorted by departure time.
    let connections: [Connection]
    let calendars: [GTFSCalendar]
    let timeZone: TimeZone
    let footpaths: [[(to: Int, seconds: Int)]]
    let tripCountByService: [String: Int]
    /// Median scheduled seconds from departing `a` to arriving `b`, keyed by `a << 32 | b`.
    let medianRideSeconds: [Int: Int]
    /// Median scheduled dwell per station.
    let medianDwellSeconds: [Int: Int]

    init(feed: GTFSFeed, built: GTFSNetworkBuilder.Result) {
        let stationIDs = built.network.stations.map(\.id)
        let stationIndex = Dictionary(uniqueKeysWithValues: stationIDs.enumerated().map { ($1, $0) })

        var stopTimesByTrip: [String: [GTFSStopTime]] = [:]
        for stopTime in feed.stopTimes { stopTimesByTrip[stopTime.tripID, default: []].append(stopTime) }

        var trips: [Trip] = []
        var connections: [Connection] = []
        var tripCountByService: [String: Int] = [:]
        var rideSamples: [Int: [Int]] = [:]
        var dwellSamples: [Int: [Int]] = [:]

        for gtfsTrip in feed.trips {
            guard let lineID = built.lineIDForRoute[gtfsTrip.routeID],
                  let times = stopTimesByTrip[gtfsTrip.id] else { continue }
            var stops: [TripStop] = []
            for stopTime in times.sorted(by: { $0.sequence < $1.sequence }) {
                guard let stationID = built.stationIDForStop[stopTime.stopID], let station = stationIndex[stationID] else { continue }
                let stop = TripStop(station: Int32(station), arrival: Int32(stopTime.arrival.secondsSinceMidnight),
                                    departure: Int32(stopTime.departure.secondsSinceMidnight))
                // Two consecutive platforms of the same station: keep first arrival, last departure.
                if let last = stops.last, last.station == stop.station {
                    stops[stops.count - 1] = TripStop(station: last.station, arrival: last.arrival, departure: stop.departure)
                } else {
                    stops.append(stop)
                }
            }
            guard stops.count >= 2 else { continue }
            let tripIndex = Int32(trips.count)
            for (position, pair) in zip(stops, stops.dropFirst()).enumerated() where pair.1.arrival >= pair.0.departure {
                connections.append(Connection(fromStation: pair.0.station, toStation: pair.1.station, departure: pair.0.departure,
                                              arrival: pair.1.arrival, trip: tripIndex, position: Int32(position)))
                rideSamples[Int(pair.0.station) << 32 | Int(pair.1.station), default: []].append(Int(pair.1.arrival - pair.0.departure))
            }
            for stop in stops.dropFirst().dropLast() {
                dwellSamples[Int(stop.station), default: []].append(Int(stop.departure - stop.arrival))
            }
            trips.append(Trip(id: gtfsTrip.id, routeID: gtfsTrip.routeID, lineID: lineID, serviceID: gtfsTrip.serviceID, stops: stops))
            tripCountByService[gtfsTrip.serviceID, default: 0] += 1
        }
        connections.sort { ($0.departure, $0.arrival) < ($1.departure, $1.arrival) }

        var footpaths = Array(repeating: [(to: Int, seconds: Int)](), count: stationIDs.count)
        for transfer in built.network.transfers {
            guard let a = stationIndex[transfer.from], let b = stationIndex[transfer.to] else { continue }
            footpaths[a].append((b, transfer.walkingSeconds))
            footpaths[b].append((a, transfer.walkingSeconds))
        }

        self.stationIDs = stationIDs
        self.stationIndex = stationIndex
        self.trips = trips
        self.connections = connections
        self.calendars = feed.calendars
        self.timeZone = feed.timeZone
        self.footpaths = footpaths
        self.tripCountByService = tripCountByService
        self.medianRideSeconds = rideSamples.mapValues(Self.median)
        self.medianDwellSeconds = dwellSamples.mapValues(Self.median)
    }

    var serviceIDs: [String] {
        let fromCalendar = calendars.map(\.serviceID)
        return fromCalendar.isEmpty ? tripCountByService.keys.sorted() : fromCalendar
    }

    var calendarRange: ClosedRange<GTFSDate>? {
        guard let start = calendars.map(\.startDate).min(), let end = calendars.map(\.endDate).max() else { return nil }
        return start...end
    }

    // MARK: Service resolution

    func resolve(_ day: TimetableDay) -> ServiceResolution {
        switch day {
        case .pattern(let serviceID):
            let count = tripCountByService[serviceID, default: 0]
            var note = "Using the “\(Self.displayName(forService: serviceID))” timetable pattern"
            if let range = calendarRange { note += " (published for \(range.lowerBound) to \(range.upperBound))" }
            note += ", not a specific date."
            if count == 0 { note += " This pattern has no trips in the dataset." }
            return ServiceResolution(day: day, serviceIDs: [serviceID], tripCount: count, note: note)

        case .weekdayPattern(let date):
            let services = Set(calendars.filter { $0.runs(onWeekday: date.isoWeekday) }.map(\.serviceID))
            let count = services.reduce(0) { $0 + tripCountByService[$1, default: 0] }
            var note = "Times from the timetable's \(services.sorted().map(Self.displayName(forService:)).joined(separator: ", ")) pattern"
            if let range = calendarRange { note += ", published for \(range.lowerBound.displayText) – \(range.upperBound.displayText)" }
            note += ". It may not match the service running on \(date.displayText)."
            return ServiceResolution(day: day, serviceIDs: services, tripCount: count, note: note)

        case .date(let date):
            guard !calendars.isEmpty else {
                let all = Set(tripCountByService.keys)
                return ServiceResolution(day: day, serviceIDs: all, tripCount: trips.count,
                                         note: "The dataset has no service calendar, so every trip is treated as running.")
            }
            let active = Set(calendars.filter { $0.isActive(on: date) }.map(\.serviceID))
            let count = active.reduce(0) { $0 + tripCountByService[$1, default: 0] }
            var note: String?
            if active.isEmpty, let range = calendarRange, !range.contains(date) {
                note = date > range.upperBound
                    ? "The timetable in this dataset ended on \(range.upperBound). No service is scheduled for \(date). Pick a timetable pattern to see static estimates."
                    : "The timetable in this dataset starts on \(range.lowerBound). No service is scheduled for \(date)."
            } else if active.isEmpty {
                note = "No service runs on \(date) according to the calendar."
            } else if count == 0 {
                note = "The \(active.sorted().map(Self.displayName(forService:)).joined(separator: ", ")) service has no trips in this dataset."
            }
            return ServiceResolution(day: day, serviceIDs: active, tripCount: count, note: note)
        }
    }

    static func displayName(forService serviceID: String) -> String {
        serviceID.replacingOccurrences(of: "_", with: " ").capitalized
    }

    // MARK: Ride time estimates

    /// Typical scheduled ride time for `route`: median run times between
    /// consecutive stations, median dwell at intermediate stations, plus
    /// `transferSeconds` per change and walking time for walks. `nil` if any
    /// hop has no scheduled trips in that direction.
    func typicalDurationSeconds(for route: Route, transferSeconds: Int) -> Int? {
        typicalArrivalOffsets(for: route, transferSeconds: transferSeconds)?.last
    }

    /// Seconds from leaving the origin to arriving at each stop of `route`, from
    /// median run and dwell times. Waiting for trains is not included. `nil` if
    /// any hop has no scheduled trips in that direction.
    func typicalArrivalOffsets(for route: Route, transferSeconds: Int) -> [Int]? {
        var offsets = [0]
        var total = 0
        for (legIndex, leg) in route.legs.enumerated() {
            if leg.line.isWalking {
                guard let a = stationIndex[leg.stations[0].id], let b = stationIndex[leg.stations[1].id],
                      let walk = footpaths[a].first(where: { $0.to == b }) else { return nil }
                total += walk.seconds
                offsets.append(total)
                continue
            }
            if legIndex > 0 && !route.legs[legIndex - 1].line.isWalking { total += transferSeconds }
            for (index, pair) in zip(leg.stations, leg.stations.dropFirst()).enumerated() {
                guard let a = stationIndex[pair.0.id], let b = stationIndex[pair.1.id],
                      let ride = medianRideSeconds[a << 32 | b] else { return nil }
                if index > 0 { total += medianDwellSeconds[a] ?? 0 }
                total += ride
                offsets.append(total)
            }
        }
        return offsets.count == route.stops.count ? offsets : nil
    }

    /// The absolute time of `seconds` after midnight on `serviceDate`, in the feed's time zone.
    /// GTFS times past 24:00 land on the following calendar day.
    func absoluteDate(serviceDate: GTFSDate, seconds: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let midnight = calendar.date(from: DateComponents(year: serviceDate.year, month: serviceDate.month, day: serviceDate.day))!
        return midnight.addingTimeInterval(TimeInterval(seconds))
    }

    /// The service date and seconds-after-midnight of `date` in the feed's time zone.
    func serviceDateAndSeconds(_ date: Date) -> (date: GTFSDate, seconds: Int) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return (GTFSDate(year: parts.year!, month: parts.month!, day: parts.day!),
                parts.hour! * 3600 + parts.minute! * 60 + parts.second!)
    }

    private static func median(_ values: [Int]) -> Int {
        let sorted = values.sorted()
        return sorted[sorted.count / 2]
    }
}
