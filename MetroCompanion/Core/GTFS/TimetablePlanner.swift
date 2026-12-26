//
//  TimetablePlanner.swift
//  MetroCompanion
//

import Foundation

/// A journey built from scheduled trips. These are static timetable
/// estimates, not live train positions or predictions.
nonisolated struct ScheduledJourney: Hashable, Sendable {
    nonisolated enum Leg: Hashable, Sendable {
        case ride(Ride)
        case walk(Walk)
    }

    nonisolated struct Ride: Hashable, Sendable {
        let tripID: String
        let routeID: String
        let lineID: MetroLine.ID
        /// Boarding station first, alighting station last.
        let stops: [Stop]

        var departure: GTFSTime { stops[0].departure }
        var arrival: GTFSTime { stops[stops.count - 1].arrival }
    }

    nonisolated struct Stop: Hashable, Sendable {
        let stationID: Station.ID
        let arrival: GTFSTime
        let departure: GTFSTime
    }

    nonisolated struct Walk: Hashable, Sendable {
        let fromStationID: Station.ID
        let toStationID: Station.ID
        let seconds: Int
    }

    let legs: [Leg]
    let departure: GTFSTime
    let arrival: GTFSTime
    let resolution: ServiceResolution
    /// True when the journey uses the previous service day's after-midnight trips.
    let usesPreviousServiceDay: Bool

    var durationSeconds: Int { arrival.secondsSinceMidnight - departure.secondsSinceMidnight }
    var rides: [Ride] {
        legs.compactMap { if case .ride(let ride) = $0 { ride } else { nil } }
    }
    var numberOfChanges: Int { max(rides.count - 1, 0) }

    /// Station IDs visited, in order, without repeats at changes.
    var stationIDs: [Station.ID] {
        var result: [Station.ID] = []
        for leg in legs {
            let ids: [Station.ID] = switch leg {
            case .ride(let ride): ride.stops.map(\.stationID)
            case .walk(let walk): [walk.fromStationID, walk.toStationID]
            }
            for id in ids where result.last != id { result.append(id) }
        }
        return result
    }
}

/// Earliest-arrival journeys over scheduled trips (Connection Scan Algorithm).
///
/// Only trips whose service is active for the chosen `TimetableDay` are used.
/// Changing trains at a station requires `minimumTransferSeconds`; walking
/// transfers use their stated walking time.
nonisolated struct TimetablePlanner: Sendable {
    let timetable: Timetable
    /// Assumed minimum time to change trains within a station.
    var minimumTransferSeconds = 180

    enum PlanningError: Error, Equatable {
        case unknownStation(Station.ID)
        case sameStation
        /// No services are active for the selected day; see the resolution's note.
        case noService(ServiceResolution)
        /// Services run, but no trip sequence reaches the destination after the given time.
        case noJourney(ServiceResolution)
    }

    /// Restricts a scan to one route: only hops between consecutive route stops,
    /// on that hop's line, plus the route's own walking transfers.
    private struct RouteFilter {
        /// `from << 32 | to` → required line.
        let hops: [Int: MetroLine.ID]
        let footpaths: [Int: [(to: Int, seconds: Int)]]
    }

    /// Plans the earliest-arrival journey departing at or after `time`.
    ///
    /// For `.date` days this also considers the previous service day's trips
    /// that run past midnight (GTFS times ≥ 24:00).
    func plan(from origin: Station.ID, to destination: Station.ID, day: TimetableDay, departingAt time: GTFSTime) throws(PlanningError) -> ScheduledJourney {
        try plan(from: origin, to: destination, day: day, departingAt: time, filter: nil)
    }

    /// Times exactly `route`: the same stations, in order, on the same lines.
    /// Trains may change within a line (e.g. where a branch's trips end); the
    /// result never takes a different path than the one the rider chose.
    func plan(route: Route, day: TimetableDay, departingAt time: GTFSTime) throws(PlanningError) -> ScheduledJourney {
        var hops: [Int: MetroLine.ID] = [:]
        var footpaths: [Int: [(to: Int, seconds: Int)]] = [:]
        for (a, b) in zip(route.stops, route.stops.dropFirst()) {
            guard let from = timetable.stationIndex[a.station.id] else { throw .unknownStation(a.station.id) }
            guard let to = timetable.stationIndex[b.station.id] else { throw .unknownStation(b.station.id) }
            if a.line.isWalking {
                guard let walk = timetable.footpaths[from].first(where: { $0.to == to }) else { throw .noJourney(timetable.resolve(day)) }
                footpaths[from, default: []].append(walk)
            } else {
                hops[from << 32 | to] = a.line.id
            }
        }
        return try plan(from: route.origin.id, to: route.destination.id, day: day, departingAt: time,
                        filter: RouteFilter(hops: hops, footpaths: footpaths))
    }

    private func plan(from origin: Station.ID, to destination: Station.ID, day: TimetableDay, departingAt time: GTFSTime, filter: RouteFilter?) throws(PlanningError) -> ScheduledJourney {
        guard let o = timetable.stationIndex[origin] else { throw .unknownStation(origin) }
        guard let d = timetable.stationIndex[destination] else { throw .unknownStation(destination) }
        guard o != d else { throw .sameStation }

        let resolution = timetable.resolve(day)
        var candidates: [ScheduledJourney] = []
        if resolution.tripCount > 0,
           let journey = latestDepartureScan(from: o, to: d, departAfter: time.secondsSinceMidnight, services: resolution.serviceIDs, filter: filter) {
            candidates.append(ScheduledJourney(legs: journey.legs, departure: journey.departure, arrival: journey.arrival,
                                               resolution: resolution, usesPreviousServiceDay: false))
        }
        if case .date(let date) = day {
            let previous = timetable.resolve(.date(date.adding(days: -1)))
            if previous.tripCount > 0,
               let journey = latestDepartureScan(from: o, to: d, departAfter: time.secondsSinceMidnight + 86_400, services: previous.serviceIDs, filter: filter) {
                // Times stay on the previous day's clock (≥ 24:00); comparison subtracts a day.
                candidates.append(ScheduledJourney(legs: journey.legs, departure: journey.departure, arrival: journey.arrival,
                                                   resolution: previous, usesPreviousServiceDay: true))
            }
        }
        guard let best = candidates.min(by: { arrivalOnQueryClock($0) < arrivalOnQueryClock($1) }) else {
            throw resolution.tripCount == 0 ? .noService(resolution) : .noJourney(resolution)
        }
        return best
    }

    private func arrivalOnQueryClock(_ journey: ScheduledJourney) -> Int {
        journey.arrival.secondsSinceMidnight - (journey.usesPreviousServiceDay ? 86_400 : 0)
    }

    private enum Inbound {
        case ride(enter: Int, exit: Int)
        case walk(from: Int, seconds: Int)
    }

    private typealias ScanResult = (legs: [ScheduledJourney.Leg], departure: GTFSTime, arrival: GTFSTime)

    /// Finds the earliest arrival, then the latest departure that still achieves it.
    ///
    /// Plain earliest-arrival scans happily board the first train and wait
    /// somewhere for hours (e.g. riding to a terminus to catch a train back),
    /// so among equally early arrivals we prefer the one that leaves last.
    private func latestDepartureScan(from origin: Int, to target: Int, departAfter start: Int, services: Set<String>, filter: RouteFilter?) -> ScanResult? {
        guard var best = scan(from: origin, to: target, departAfter: start, services: services, filter: filter) else { return nil }
        let arrival = best.arrival.secondsSinceMidnight
        // Arrival is non-decreasing in departure time, so binary search the latest start that keeps it.
        var low = best.departure.secondsSinceMidnight + 1, high = arrival
        while low <= high {
            let mid = (low + high) / 2
            if let later = scan(from: origin, to: target, departAfter: mid, services: services, filter: filter),
               later.arrival.secondsSinceMidnight == arrival {
                best = later
                low = later.departure.secondsSinceMidnight + 1
            } else {
                high = mid - 1
            }
        }
        return (mergeRedundantChanges(best.legs), best.departure, best.arrival)
    }

    /// Removes changes where the earlier train continues to the later ride's
    /// destination and arrives no later.
    private func mergeRedundantChanges(_ legs: [ScheduledJourney.Leg]) -> [ScheduledJourney.Leg] {
        var result = legs
        var index = 0
        while index + 1 < result.count {
            guard case .ride(let first) = result[index], case .ride(let second) = result[index + 1],
                  let trip = timetable.trips.first(where: { $0.id == first.tripID }),
                  let boardPosition = trip.stops.firstIndex(where: { timetable.stationIDs[Int($0.station)] == first.stops[0].stationID && GTFSTime(seconds: Int($0.departure)) == first.departure }),
                  let alightPosition = trip.stops[boardPosition...].firstIndex(where: { timetable.stationIDs[Int($0.station)] == second.stops.last!.stationID }),
                  Int(trip.stops[alightPosition].arrival) <= second.arrival.secondsSinceMidnight else {
                index += 1
                continue
            }
            let stops = trip.stops[boardPosition...alightPosition].map { stop in
                ScheduledJourney.Stop(stationID: timetable.stationIDs[Int(stop.station)],
                                      arrival: GTFSTime(seconds: Int(stop.arrival)), departure: GTFSTime(seconds: Int(stop.departure)))
            }
            result[index] = .ride(.init(tripID: first.tripID, routeID: first.routeID, lineID: first.lineID, stops: stops))
            result.remove(at: index + 1)
        }
        return result
    }

    private func scan(from origin: Int, to target: Int, departAfter start: Int, services: Set<String>, filter: RouteFilter?) -> ScanResult? {
        let stationCount = timetable.stationIDs.count
        let tripActive = timetable.trips.map { services.contains($0.serviceID) }
        var earliest = Array(repeating: Int.max, count: stationCount)
        var reachedByRide = Array(repeating: false, count: stationCount)
        var inbound = Array<Inbound?>(repeating: nil, count: stationCount)
        var tripEnter = Array(repeating: -1, count: timetable.trips.count)

        let footpathsFrom: (Int) -> [(to: Int, seconds: Int)] = { station in
            filter.map { $0.footpaths[station] ?? [] } ?? self.timetable.footpaths[station]
        }

        earliest[origin] = start
        for path in footpathsFrom(origin) {
            earliest[path.to] = start + path.seconds
            inbound[path.to] = .walk(from: origin, seconds: path.seconds)
        }

        let connections = timetable.connections
        var low = 0, high = connections.count
        while low < high {
            let mid = (low + high) / 2
            if Int(connections[mid].departure) < start { low = mid + 1 } else { high = mid }
        }

        for index in low..<connections.count {
            let c = connections[index]
            let trip = Int(c.trip)
            guard tripActive[trip] else { continue }
            if let filter, filter.hops[Int(c.fromStation) << 32 | Int(c.toStation)] != timetable.trips[trip].lineID { continue }
            if earliest[target] <= Int(c.departure) { break }

            if tripEnter[trip] < 0 {
                let from = Int(c.fromStation)
                guard earliest[from] != .max else { continue }
                let ready = earliest[from] + (reachedByRide[from] && from != origin ? minimumTransferSeconds : 0)
                guard ready <= Int(c.departure) else { continue }
                tripEnter[trip] = index
            }

            let to = Int(c.toStation)
            if Int(c.arrival) < earliest[to] {
                earliest[to] = Int(c.arrival)
                reachedByRide[to] = true
                inbound[to] = .ride(enter: tripEnter[trip], exit: index)
                for path in footpathsFrom(to) where Int(c.arrival) + path.seconds < earliest[path.to] {
                    earliest[path.to] = Int(c.arrival) + path.seconds
                    reachedByRide[path.to] = false
                    inbound[path.to] = .walk(from: to, seconds: path.seconds)
                }
            }
        }

        guard earliest[target] != .max else { return nil }

        // Walk the inbound pointers back to the origin.
        var legs: [ScheduledJourney.Leg] = []
        var station = target
        var guardCount = 0
        while station != origin, let step = inbound[station] {
            guardCount += 1
            if guardCount > stationCount * 2 { return nil } // defensive: malformed pointer chain
            switch step {
            case .ride(let enter, let exit):
                let first = connections[enter], last = connections[exit]
                let trip = timetable.trips[Int(first.trip)]
                let stops = trip.stops[Int(first.position)...Int(last.position) + 1].map { stop in
                    ScheduledJourney.Stop(stationID: timetable.stationIDs[Int(stop.station)],
                                          arrival: GTFSTime(seconds: Int(stop.arrival)),
                                          departure: GTFSTime(seconds: Int(stop.departure)))
                }
                legs.insert(.ride(.init(tripID: trip.id, routeID: trip.routeID, lineID: trip.lineID, stops: stops)), at: 0)
                station = Int(first.fromStation)
            case .walk(let from, let seconds):
                legs.insert(.walk(.init(fromStationID: timetable.stationIDs[from], toStationID: timetable.stationIDs[station], seconds: seconds)), at: 0)
                station = from
            }
        }
        guard station == origin, !legs.isEmpty else { return nil }

        let departure: Int
        if case .ride(let ride) = legs[0] {
            departure = ride.departure.secondsSinceMidnight
        } else if case .walk(let walk) = legs[0], legs.count > 1, case .ride(let ride) = legs[1] {
            // Starting on foot: leave in time to walk to the first train.
            departure = ride.departure.secondsSinceMidnight - walk.seconds
        } else {
            departure = start
        }
        return (legs, GTFSTime(seconds: departure), GTFSTime(seconds: earliest[target]))
    }
}
