//
//  JourneyTimingEngine.swift
//  MetroCompanion
//

import Foundation

/// Computes the remaining journey for a chosen route, from a checkpoint (the
/// origin, or the last confirmed station) at a given time, using the static
/// GTFS timetable. Everything it returns is a published-schedule estimate (or a
/// weaker, labelled approximation); none of it is a live prediction.
///
/// Order of preference:
/// 1. `.scheduled`: specific trips the service calendar says run on the travel
///    date, following the route's exact stations and lines (stop_times.txt,
///    trips.txt, calendar.txt);
/// 2. `.timetablePattern`: the same, but from a service pattern the calendar
///    doesn't confirm for that date (expired timetable, or chosen explicitly);
/// 3. `.typicalRunTimes`: median run and dwell times between stations, with no
///    waiting for trains included;
/// 4. `.unavailable`, with the reason.
nonisolated struct JourneyTimingEngine: Sendable {
    let timetable: Timetable?
    /// Assumed minimum time to change trains within a station. The feed has no
    /// transfers.txt, so this is a planning assumption, not data.
    var minimumTransferSeconds = 180

    /// Plans the rest of `route` from `fromStopIndex`, leaving at `departure`.
    /// If that stop is an interchange the rider has just reached, the change of
    /// trains is still ahead of them and is included.
    func plan(route: Route, fromStopIndex: Int = 0, departure: Date, choice: TimetableChoice = .automatic, now: Date = .now) -> JourneyTimingPlan {
        let stopCount = route.stops.count
        guard let remaining = route.suffix(from: fromStopIndex) else {
            return .unavailable(reason: "Already at the destination.", choice: choice, requestedDeparture: departure,
                                stopCount: stopCount, fromStopIndex: fromStopIndex, now: now)
        }
        guard let timetable else {
            return .unavailable(reason: "This station data has no timetable, so no ETA can be calculated.",
                                choice: choice, requestedDeparture: departure, stopCount: stopCount, fromStopIndex: fromStopIndex, now: now)
        }

        // Reached an in-station change: the next train can't be boarded within the change time.
        let changingHere = fromStopIndex > 0 && route.stops[fromStopIndex].role == .interchange && !route.stops[fromStopIndex].line.isWalking
        let boardAfter = departure.addingTimeInterval(changingHere ? TimeInterval(minimumTransferSeconds) : 0)

        let planner = TimetablePlanner(timetable: timetable, minimumTransferSeconds: minimumTransferSeconds)
        let (serviceDate, seconds) = timetable.serviceDateAndSeconds(boardAfter)
        let time = GTFSTime(seconds: seconds)
        var fallbackNote: String?

        func attempt(_ day: TimetableDay, basis: JourneyTimingPlan.Basis) -> JourneyTimingPlan? {
            do throws(TimetablePlanner.PlanningError) {
                let journey = try planner.plan(route: remaining, day: day, departingAt: time)
                let date = journey.usesPreviousServiceDay ? serviceDate.adding(days: -1) : serviceDate
                return scheduledPlan(journey, serviceDate: date, basis: basis, choice: choice, route: route, offset: fromStopIndex,
                                     changingHere: changingHere, timetable: timetable, departure: departure, now: now)
            } catch {
                switch error {
                case .noService(let resolution), .noJourney(let resolution):
                    fallbackNote = fallbackNote ?? resolution.note ?? "No scheduled train on this route after \(time.clockText)."
                case .unknownStation, .sameStation:
                    fallbackNote = fallbackNote ?? "This route isn't in the timetable."
                }
                return nil
            }
        }

        switch choice {
        case .automatic:
            if let plan = attempt(.date(serviceDate), basis: .scheduled) { return plan }
            // Only when the calendar doesn't cover the date at all; never to fill a gap on a valid date.
            if let range = timetable.calendarRange, !range.contains(serviceDate),
               let plan = attempt(.weekdayPattern(of: serviceDate), basis: .timetablePattern) {
                return plan
            }
        case .pattern(let serviceID):
            if let plan = attempt(.pattern(serviceID: serviceID), basis: .timetablePattern) { return plan }
        }

        return typicalPlan(route: route, remaining: remaining, offset: fromStopIndex, changingHere: changingHere,
                           timetable: timetable, departure: departure, choice: choice, reason: fallbackNote, now: now)
    }

    // MARK: Scheduled trips

    private func scheduledPlan(
        _ journey: ScheduledJourney, serviceDate: GTFSDate, basis: JourneyTimingPlan.Basis, choice: TimetableChoice,
        route: Route, offset: Int, changingHere: Bool, timetable: Timetable, departure: Date, now: Date
    ) -> JourneyTimingPlan? {
        func date(_ time: GTFSTime) -> Date { timetable.absoluteDate(serviceDate: serviceDate, seconds: time.secondsSinceMidnight) }
        func secondsBetween(_ a: Date, _ b: Date) -> Int { max(0, Int(b.timeIntervalSince(a).rounded())) }
        let source: JourneySegment.Source = basis == .scheduled ? .scheduled : .timetablePattern

        // Align each leg with the route's stops (the scan was constrained to the route).
        var arrivals = [Date?](repeating: nil, count: route.stops.count)
        var spans: [(start: Int, end: Int)] = []
        var routeIndex = offset
        for (legIndex, leg) in journey.legs.enumerated() {
            let stationIDs: [Station.ID]
            let times: [GTFSTime?]
            switch leg {
            case .ride(let ride):
                stationIDs = ride.stops.map(\.stationID)
                times = ride.stops.map(\.arrival)
            case .walk(let walk):
                stationIDs = [walk.fromStationID, walk.toStationID]
                times = [nil, nil]
            }
            let start = legIndex == 0 ? routeIndex : routeIndex - 1
            for (position, stationID) in stationIDs.enumerated() {
                if position == 0, legIndex > 0 { continue } // shared with the previous leg's last stop
                guard routeIndex < route.stops.count, route.stops[routeIndex].station.id == stationID else { return nil }
                if let time = times[position] { arrivals[routeIndex] = date(time) }
                routeIndex += 1
            }
            spans.append((start, routeIndex - 1))
        }
        guard routeIndex == route.stops.count, let firstRide = journey.rides.first else { return nil }

        // Segments: wait/transfer at the checkpoint, then rides joined by transfers or walks.
        var segments: [JourneySegment] = []
        var cursor = departure
        var legIndex = 0
        if case .walk = journey.legs[0] {
            // Starting with an inferred walk: walking plus any wait, until the first train leaves.
            segments.append(JourneySegment(kind: .walk, fromStopIndex: spans[0].start, toStopIndex: spans[0].end,
                                           seconds: secondsBetween(cursor, date(firstRide.departure)), source: .inferredWalk,
                                           lineName: route.stops[spans[0].end].line.name))
            legIndex = 1
        } else {
            segments.append(JourneySegment(kind: changingHere ? .transfer : .wait, fromStopIndex: offset, toStopIndex: offset,
                                           seconds: secondsBetween(cursor, date(firstRide.departure)),
                                           source: changingHere ? .assumedTransfer : source,
                                           lineName: route.stops[offset].line.name))
        }
        cursor = date(firstRide.departure)

        var milestones: [JourneyMilestone] = []
        while legIndex < journey.legs.count {
            guard case .ride(let ride) = journey.legs[legIndex] else { return nil }
            let span = spans[legIndex]
            let rideEnd = date(ride.arrival)
            segments.append(JourneySegment(kind: .ride, fromStopIndex: span.start, toStopIndex: span.end,
                                           seconds: secondsBetween(date(ride.departure), rideEnd), source: source,
                                           lineName: route.stops[span.start].line.name))
            cursor = rideEnd
            guard legIndex + 1 < journey.legs.count else { break }

            let station = route.stops[span.end].station
            let isWalk: Bool
            let nextRideIndex: Int
            if case .walk = journey.legs[legIndex + 1] { isWalk = true; nextRideIndex = legIndex + 2 } else { isWalk = false; nextRideIndex = legIndex + 1 }
            guard nextRideIndex < journey.legs.count, case .ride(let next) = journey.legs[nextRideIndex] else { return nil }
            let connecting = date(next.departure)
            let line = route.stops[spans[nextRideIndex].start].line
            let kind: JourneyMilestone.Kind = isWalk ? .walk : (ride.lineID == next.lineID ? .trainChange : .lineChange)
            segments.append(JourneySegment(kind: isWalk ? .walk : .transfer, fromStopIndex: span.end,
                                           toStopIndex: isWalk ? spans[legIndex + 1].end : span.end,
                                           seconds: secondsBetween(cursor, connecting),
                                           source: isWalk ? .inferredWalk : source, lineName: line.name))
            milestones.append(milestone(kind, stopIndex: span.end, station: station, line: line,
                                        walkTo: isWalk ? route.stops[span.end + 1].station.name : nil,
                                        checkpoint: departure, segments: segments, connecting: connecting))
            cursor = connecting
            legIndex = nextRideIndex
        }
        let eta = date(journey.arrival)
        milestones.append(milestone(.destination, stopIndex: route.stops.count - 1, station: route.destination, line: nil, walkTo: nil,
                                    checkpoint: departure, segments: segments, connecting: nil))
        // Walk ends have no stop times; they're reached when the next train leaves.
        for index in arrivals.indices where arrivals[index] == nil && index > offset { arrivals[index] = arrivals[index - 1] }

        let note: String? = switch basis {
        case .scheduled:
            "From the published timetable for \(serviceDate.displayText)\(journey.usesPreviousServiceDay ? " (after-midnight service)" : ""). Assumes at least \(minimumTransferSeconds / 60) min to change trains. Not live."
        default:
            journey.resolution.note
        }
        return JourneyTimingPlan(
            basis: basis, choice: choice, note: note, requestedDeparture: departure, firstDeparture: date(firstRide.departure),
            estimatedArrival: eta, milestones: milestones, segments: segments, stopArrivals: arrivals,
            tripIDs: journey.rides.map(\.tripID), fromStopIndex: offset, calculatedAt: now
        )
    }

    // MARK: Typical run times

    private func typicalPlan(
        route: Route, remaining: Route, offset: Int, changingHere: Bool, timetable: Timetable,
        departure: Date, choice: TimetableChoice, reason: String?, now: Date
    ) -> JourneyTimingPlan {
        func unavailable() -> JourneyTimingPlan {
            .unavailable(reason: (reason.map { $0 + " " } ?? "") + "Some stretches of this route have no timetabled trains, so no estimate is possible.",
                         choice: choice, requestedDeparture: departure, stopCount: route.stops.count, fromStopIndex: offset, now: now)
        }

        var segments: [JourneySegment] = []
        var arrivals = [Date?](repeating: nil, count: route.stops.count)
        var elapsed = 0
        arrivals[offset] = departure
        if changingHere {
            segments.append(JourneySegment(kind: .transfer, fromStopIndex: offset, toStopIndex: offset, seconds: minimumTransferSeconds,
                                           source: .assumedTransfer, lineName: route.stops[offset].line.name))
            elapsed += minimumTransferSeconds
        }

        var legStart = offset
        for (legIndex, leg) in remaining.legs.enumerated() {
            let legEnd = legStart + leg.stations.count - 1
            if leg.line.isWalking {
                guard let a = timetable.stationIndex[leg.stations[0].id], let b = timetable.stationIndex[leg.stations[1].id],
                      let walk = timetable.footpaths[a].first(where: { $0.to == b }) else { return unavailable() }
                segments.append(JourneySegment(kind: .walk, fromStopIndex: legStart, toStopIndex: legEnd, seconds: walk.seconds,
                                               source: .inferredWalk, lineName: route.stops[legEnd].line.name))
                elapsed += walk.seconds
                arrivals[legEnd] = departure.addingTimeInterval(TimeInterval(elapsed))
            } else {
                if legIndex > 0 && !remaining.legs[legIndex - 1].line.isWalking {
                    segments.append(JourneySegment(kind: .transfer, fromStopIndex: legStart, toStopIndex: legStart, seconds: minimumTransferSeconds,
                                                   source: .assumedTransfer, lineName: leg.line.name))
                    elapsed += minimumTransferSeconds
                }
                var rideSeconds = 0
                for (hop, pair) in zip(leg.stations, leg.stations.dropFirst()).enumerated() {
                    guard let a = timetable.stationIndex[pair.0.id], let b = timetable.stationIndex[pair.1.id],
                          let ride = timetable.medianRideSeconds[a << 32 | b] else { return unavailable() }
                    if hop > 0 { rideSeconds += timetable.medianDwellSeconds[a] ?? 0 }
                    rideSeconds += ride
                    arrivals[legStart + hop + 1] = departure.addingTimeInterval(TimeInterval(elapsed + rideSeconds))
                }
                segments.append(JourneySegment(kind: .ride, fromStopIndex: legStart, toStopIndex: legEnd, seconds: rideSeconds,
                                               source: .typicalRunTimes, lineName: leg.line.name))
                elapsed += rideSeconds
            }
            legStart = legEnd
        }

        var milestones: [JourneyMilestone] = []
        for stop in route.stops[(offset + 1)...] where stop.role == .interchange {
            let kind: JourneyMilestone.Kind = stop.line.isWalking ? .walk : .lineChange
            let line = stop.line.isWalking && stop.index + 1 < route.stops.count ? route.stops[stop.index + 1].line : stop.line
            milestones.append(milestone(kind, stopIndex: stop.index, station: stop.station, line: line,
                                        walkTo: kind == .walk ? route.stops[stop.index + 1].station.name : nil,
                                        checkpoint: departure, segments: segments, connecting: nil))
        }
        milestones.append(milestone(.destination, stopIndex: route.stops.count - 1, station: route.destination, line: nil, walkTo: nil,
                                    checkpoint: departure, segments: segments, connecting: nil))
        let why = reason.map { $0 + " " } ?? ""
        return JourneyTimingPlan(
            basis: .typicalRunTimes, choice: choice,
            note: why + "Approximate: typical run times between stations from the timetable, plus \(minimumTransferSeconds / 60) min per change. Waiting for trains isn't included.",
            requestedDeparture: departure, firstDeparture: nil, estimatedArrival: departure.addingTimeInterval(TimeInterval(elapsed)),
            milestones: milestones, segments: segments, stopArrivals: arrivals, tripIDs: [], fromStopIndex: offset, calculatedAt: now
        )
    }

    /// A milestone whose time is the sum of segments starting before its stop.
    private func milestone(
        _ kind: JourneyMilestone.Kind, stopIndex: Int, station: Station, line: MetroLine?, walkTo: String?,
        checkpoint: Date, segments: [JourneySegment], connecting: Date?
    ) -> JourneyMilestone {
        let seconds = segments.filter { $0.fromStopIndex < stopIndex }.reduce(0) { $0 + $1.seconds }
        return JourneyMilestone(kind: kind, stopIndex: stopIndex, stationName: station.name,
                                toLineName: line?.name, toLineShortName: line?.shortName, toLineColorHex: line?.colorHex,
                                walkToStationName: walkTo, secondsFromCheckpoint: seconds,
                                arrival: checkpoint.addingTimeInterval(TimeInterval(seconds)), connectingDeparture: connecting)
    }
}
