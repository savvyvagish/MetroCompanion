//
//  JourneyTimingPlan.swift
//  MetroCompanion
//

import Foundation

/// Which timetable the user wants times from.
nonisolated enum TimetableChoice: Hashable, Codable, Sendable {
    /// The service calendar for the departure date (falls back as the data requires).
    case automatic
    /// A named service pattern (e.g. "weekday"), chosen explicitly.
    case pattern(serviceID: String)
}

/// One timed piece of the remaining journey.
nonisolated struct JourneySegment: Hashable, Codable, Sendable {
    nonisolated enum Kind: String, Hashable, Codable, Sendable {
        /// Waiting at the checkpoint station for the first train.
        case wait
        /// On a train from `fromStopIndex` to `toStopIndex`.
        case ride
        /// Changing trains at `fromStopIndex` (== `toStopIndex`), including the scheduled wait.
        case transfer
        /// Walking from `fromStopIndex` to `toStopIndex` (an inferred transfer), including any wait after.
        case walk
    }

    /// Where a duration comes from, so the UI can say how much to trust it.
    nonisolated enum Source: String, Hashable, Codable, Sendable {
        /// Specific trips in stop_times.txt that the calendar says run that day.
        case scheduled
        /// Specific trips from a pattern the calendar doesn't confirm for that day.
        case timetablePattern
        /// Median run/dwell times across all trips (no specific train).
        case typicalRunTimes
        /// The assumed minimum time to change trains (no transfers.txt in the feed).
        case assumedTransfer
        /// Walking time estimated from station coordinates.
        case inferredWalk
    }

    let kind: Kind
    let fromStopIndex: Int
    let toStopIndex: Int
    let seconds: Int
    let source: Source
    /// For rides, the line ridden; for transfers and walks, the line changed to.
    let lineName: String?
}

/// One point on the journey the rider cares about: a change, or the destination.
nonisolated struct JourneyMilestone: Identifiable, Hashable, Codable, Sendable {
    nonisolated enum Kind: String, Hashable, Codable, Sendable {
        /// Change to a different line at the same station.
        case lineChange
        /// Change trains without changing line (a branch's trips end here).
        case trainChange
        /// Walk to a nearby station (an inferred transfer) and continue on another line.
        case walk
        case destination
    }

    let kind: Kind
    /// Index in the journey's `Route.stops`.
    let stopIndex: Int
    let stationName: String
    /// The line to continue on (nil for the destination).
    let toLineName: String?
    let toLineShortName: String?
    let toLineColorHex: String?
    /// For `.walk`: where to walk to.
    let walkToStationName: String?
    /// Estimated time from the plan's checkpoint until arriving at this station.
    let secondsFromCheckpoint: Int
    /// The same moment as a clock time, for planning screens.
    let arrival: Date
    /// Scheduled departure of the connecting train, when a specific trip is known.
    let connectingDeparture: Date?

    var id: Int { stopIndex }
    var isChange: Bool { kind != .destination }
}

/// Timing for the rest of a journey, measured from a confirmed checkpoint.
///
/// A plan is a list of segments from `fromStopIndex` onward. Remaining time is
/// the sum of those segments; completed segments aren't in the plan at all. The
/// plan is rebuilt from the new checkpoint whenever the rider confirms progress,
/// so it never relies on the clock to say where the rider is.
nonisolated struct JourneyTimingPlan: Hashable, Codable, Sendable {
    nonisolated enum Basis: String, Hashable, Codable, Sendable {
        /// Specific trips that the service calendar says run on the travel date.
        case scheduled
        /// Specific trips from a timetable pattern that the calendar doesn't confirm for this date.
        case timetablePattern
        /// Median run times between stations, with no specific trains and no waiting time.
        case typicalRunTimes
        /// Not enough data for any estimate.
        case unavailable
    }

    let basis: Basis
    /// The timetable choice that produced this plan; reused when recalculating.
    let choice: TimetableChoice
    /// Caveat or reason, in plain language (e.g. that the timetable has expired).
    let note: String?
    /// The checkpoint time: when the rider set off, or confirmed `fromStopIndex`.
    let requestedDeparture: Date
    /// Scheduled departure of the first train after the checkpoint (scheduled/pattern only).
    let firstDeparture: Date?
    let estimatedArrival: Date?
    /// Changes in order, then the destination. Empty when `.unavailable`.
    let milestones: [JourneyMilestone]
    /// Ordered segments from the checkpoint to the destination.
    let segments: [JourneySegment]
    /// Estimated arrival at every route stop (aligned with `Route.stops`; nil before `fromStopIndex`).
    let stopArrivals: [Date?]
    /// GTFS trip IDs used, in order. Empty unless specific trips were found.
    let tripIDs: [String]
    /// The checkpoint stop: the origin, or the last confirmed station.
    let fromStopIndex: Int
    let calculatedAt: Date

    var hasETA: Bool { estimatedArrival != nil }
    var changes: [JourneyMilestone] { milestones.filter(\.isChange) }
    var checkpointTime: Date { requestedDeparture }

    /// Estimated time from the checkpoint to the destination. Nil when there's no estimate.
    var totalSeconds: Int? { hasETA ? segments.reduce(0) { $0 + $1.seconds } : nil }

    /// True when waiting for the first train isn't included (typical run times only).
    var excludesWaiting: Bool { basis == .typicalRunTimes && !segments.contains { $0.kind == .wait } }

    /// Estimated time from the checkpoint until arriving at `stopIndex`: every segment
    /// that starts before that stop. The transfer *at* a stop starts there, so it's
    /// counted for later stops but not for arriving at that one.
    func secondsFromCheckpoint(toStopIndex stopIndex: Int) -> Int {
        segments.filter { $0.fromStopIndex < stopIndex }.reduce(0) { $0 + $1.seconds }
    }

    /// Short label shown next to every time derived from this plan.
    var basisLabel: String {
        switch basis {
        case .scheduled: "Scheduled"
        case .timetablePattern: "Timetable pattern"
        case .typicalRunTimes: "Approximate"
        case .unavailable: "No ETA"
        }
    }

    static func unavailable(reason: String, choice: TimetableChoice, requestedDeparture: Date, stopCount: Int, fromStopIndex: Int, now: Date) -> JourneyTimingPlan {
        JourneyTimingPlan(basis: .unavailable, choice: choice, note: reason, requestedDeparture: requestedDeparture,
                          firstDeparture: nil, estimatedArrival: nil, milestones: [], segments: [],
                          stopArrivals: Array(repeating: nil, count: stopCount),
                          tripIDs: [], fromStopIndex: fromStopIndex, calculatedAt: now)
    }
}
