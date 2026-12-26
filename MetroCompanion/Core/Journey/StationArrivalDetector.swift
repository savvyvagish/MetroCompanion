//
//  StationArrivalDetector.swift
//  MetroCompanion
//

import Foundation

/// A position sample from the phone. Plain values so detection can be tested
/// with simulated samples, without Core Location.
nonisolated struct LocationSample: Hashable, Sendable {
    let latitude: Double
    let longitude: Double
    /// Horizontal accuracy radius in metres; negative means invalid.
    let accuracy: Double
    let timestamp: Date
}

/// What the app can say about the rider's position beyond the last confirmed
/// station. Only `JourneyProgress` holds confirmed progress; this is never
/// written back as a confirmation except through `.reached`.
nonisolated enum ProgressEstimate: Hashable, Sendable {
    /// Tracking has started but no usable fix has arrived yet.
    case waitingForFix
    /// The last usable fix was in or near the last confirmed station.
    case atConfirmedStop
    /// The last usable fix was clearly away from the last confirmed station, but not at another one.
    case leftConfirmedStop
    /// Usable fixes put the rider at a later stop, but not enough of them yet to confirm.
    case approaching(stopIndex: Int, observations: Int, required: Int)
    /// No usable fix for a while (common underground). Progress stays at the last confirmed station.
    case signalLost(since: Date)
}

/// Turns approximate phone locations into station confirmations for one journey.
///
/// The phone's position says where the rider is, roughly; it says nothing
/// certain about the train. So detection is deliberately conservative:
/// - only stations on the selected route, after the confirmed one, are candidates;
/// - fixes with poor accuracy, or older than a few seconds, are ignored;
/// - a candidate must be the clear nearest route station (nearby stations and
///   duplicated coordinates make a fix ambiguous, and ambiguous fixes count for nothing);
/// - the rider must be seen leaving the confirmed station first (hysteresis);
/// - several qualifying fixes are needed, more (and more accurate) to skip
///   stations, e.g. after a stretch underground;
/// - progress at walking pace (with continuous fixes) is rejected, since being
///   near a station doesn't mean being on a train;
/// - without usable fixes nothing moves: the last confirmed station stands.
nonisolated struct StationArrivalDetector: Sendable {
    nonisolated struct Configuration: Hashable, Sendable {
        /// Within this distance of a station counts as being at it.
        var arrivalRadius: Double = 200
        /// Beyond this distance from the confirmed station counts as having left it.
        var departureRadius: Double = 350
        /// Fixes less accurate than this are ignored.
        var maximumAccuracy: Double = 100
        /// Fixes used to skip stations must be at least this accurate.
        var skipMaximumAccuracy: Double = 65
        /// Qualifying fixes needed to confirm the next station.
        var requiredObservations = 2
        /// Qualifying fixes needed to confirm a station further ahead (skipping some).
        var requiredSkipObservations = 3
        /// Skip evidence must span at least this long, so one burst of fixes isn't enough.
        var minimumSkipObservationSpan: TimeInterval = 10
        /// A fix only counts for a station if every other route station is at least this much further away.
        var ambiguityMargin: Double = 150
        /// Fixes older than this, relative to now, are ignored (e.g. cached fixes on start).
        var maximumSampleAge: TimeInterval = 30
        /// Evidence for a candidate station expires after this long without a new qualifying fix.
        var candidateLifetime: TimeInterval = 180
        /// Shortest time between two automatic confirmations.
        var minimumIntervalBetweenArrivals: TimeInterval = 30
        /// Progress slower than this (metres per second) between stations looks like walking, not riding.
        var minimumImpliedSpeed: Double = 2.0
        /// With no usable fix for this long, progress is reported as unknown.
        var signalLostAfter: TimeInterval = 90
    }

    nonisolated enum Assessment: Hashable, Sendable {
        /// Enough evidence: the rider is at `stopIndex`. `skippedStops` stations were passed without their own confirmation.
        case reached(stopIndex: Int, skippedStops: Int)
        case observing(stopIndex: Int, observations: Int, required: Int)
        /// Near a route station, but another station is too close to tell them apart.
        case ambiguous(stopIndex: Int)
        /// The rider seems to be at `stopIndex`, but got there at walking pace.
        case tooSlow(stopIndex: Int)
        case notYet
        case ignoredInaccurate
        case ignoredStale
        /// The journey is over, or this route has no station coordinates.
        case inactive
    }

    nonisolated struct Candidate: Hashable, Sendable {
        let stopIndex: Int
        var observations: Int
        let firstSeen: Date
        var lastSeen: Date
    }

    /// Detection state for the current hop. Kept in memory only; nothing about
    /// the rider's location is persisted.
    nonisolated struct Status: Hashable, Sendable {
        var listeningSince: Date?
        var hasDepartedCurrentStop = false
        var departedAt: Date?
        /// True if usable fixes stopped for a while since departure (e.g. underground). Then
        /// elapsed time says nothing about pace: platform waits and walking look the same.
        var signalGapSinceDeparture = false
        var candidate: Candidate?
        var lastArrivalAt: Date?
        var lastAcceptedSampleAt: Date?
        var lastAssessment: Assessment = .notYet
    }

    let configuration: Configuration
    private let coordinates: [Station.ID: (latitude: Double, longitude: Double)]

    init(coordinates: [Station.ID: (latitude: Double, longitude: Double)], configuration: Configuration = Configuration()) {
        self.coordinates = coordinates
        self.configuration = configuration
    }

    /// True when arriving at `next` can be told apart from still being at `current`.
    /// When false, that station can only be passed by a manual confirmation or a later skip.
    func canDetect(hopFrom current: Station.ID, to next: Station.ID) -> Bool {
        guard let a = coordinates[current], let b = coordinates[next] else { return false }
        return GTFSNetworkBuilder.distanceMeters(a, b) > max(configuration.departureRadius, configuration.ambiguityMargin)
    }

    // MARK: Assessment

    /// Assesses one sample against the journey, updating `status`.
    func assess(_ sample: LocationSample, journey: JourneyProgress, status: inout Status, now: Date) -> Assessment {
        guard !journey.isOver, journey.nextStop != nil else { return record(.inactive, &status) }
        guard sample.accuracy >= 0, sample.accuracy <= configuration.maximumAccuracy else {
            return record(.ignoredInaccurate, &status)
        }
        guard now.timeIntervalSince(sample.timestamp) <= configuration.maximumSampleAge,
              status.lastAcceptedSampleAt.map({ sample.timestamp >= $0 }) ?? true else {
            return record(.ignoredStale, &status)
        }

        let stops = journey.route.stops
        let current = journey.currentStopIndex
        let here = (latitude: sample.latitude, longitude: sample.longitude)
        let distances: [(index: Int, meters: Double)] = stops.compactMap { stop in
            coordinates[stop.station.id].map { (stop.index, GTFSNetworkBuilder.distanceMeters(here, $0)) }
        }
        guard let fromCurrent = distances.first(where: { $0.index == current })?.meters else {
            return record(.inactive, &status)
        }
        if let previous = status.lastAcceptedSampleAt,
           sample.timestamp.timeIntervalSince(previous) > configuration.signalLostAfter {
            status.signalGapSinceDeparture = true
        }
        status.lastAcceptedSampleAt = sample.timestamp

        // Hysteresis around the confirmed station: back inside resets, well outside marks departure.
        if fromCurrent <= configuration.arrivalRadius {
            status.hasDepartedCurrentStop = false
            status.departedAt = nil
            status.signalGapSinceDeparture = false
        } else if fromCurrent > configuration.departureRadius, !status.hasDepartedCurrentStop {
            status.hasDepartedCurrentStop = true
            status.departedAt = sample.timestamp
            status.signalGapSinceDeparture = false
        }

        if let candidate = status.candidate,
           sample.timestamp.timeIntervalSince(candidate.lastSeen) > configuration.candidateLifetime {
            status.candidate = nil
        }

        // The nearest station still ahead on the route, if the fix is within its radius.
        guard let best = distances.filter({ $0.index > current }).min(by: { $0.meters < $1.meters }),
              best.meters <= configuration.arrivalRadius else {
            return record(.notYet, &status)
        }
        // Every other station on the route (ahead, behind or current) must be clearly further away.
        if distances.contains(where: { $0.index != best.index && $0.meters < best.meters + configuration.ambiguityMargin }) {
            return record(.ambiguous(stopIndex: best.index), &status)
        }
        guard status.hasDepartedCurrentStop else { return record(.notYet, &status) }
        if let lastArrival = status.lastArrivalAt,
           sample.timestamp.timeIntervalSince(lastArrival) < configuration.minimumIntervalBetweenArrivals {
            return record(.notYet, &status)
        }

        let isSkip = best.index > current + 1
        if isSkip, sample.accuracy > configuration.skipMaximumAccuracy {
            return record(.ignoredInaccurate, &status)
        }

        var candidate = status.candidate
        if candidate?.stopIndex == best.index {
            candidate!.observations += 1
            candidate!.lastSeen = sample.timestamp
        } else {
            candidate = Candidate(stopIndex: best.index, observations: 1, firstSeen: sample.timestamp, lastSeen: sample.timestamp)
        }
        status.candidate = candidate

        let required = isSkip ? configuration.requiredSkipObservations : configuration.requiredObservations
        let span = candidate!.lastSeen.timeIntervalSince(candidate!.firstSeen)
        guard candidate!.observations >= required, !isSkip || span >= configuration.minimumSkipObservationSpan else {
            return record(.observing(stopIndex: best.index, observations: candidate!.observations, required: required), &status)
        }

        // Walking-pace check, measured from when the rider left the confirmed station.
        // Skipped after a signal gap, when elapsed time includes unobserved waiting.
        if !status.signalGapSinceDeparture, let departedAt = status.departedAt,
           let from = coordinates[stops[current].station.id], let to = coordinates[stops[best.index].station.id] {
            let elapsed = sample.timestamp.timeIntervalSince(departedAt)
            if elapsed > 0, GTFSNetworkBuilder.distanceMeters(from, to) / elapsed < configuration.minimumImpliedSpeed {
                return record(.tooSlow(stopIndex: best.index), &status)
            }
        }

        status.lastArrivalAt = sample.timestamp
        resetForNewStop(&status)
        return record(.reached(stopIndex: best.index, skippedStops: best.index - current - 1), &status)
    }

    /// Call after the confirmed station changes for any reason (including a
    /// manual confirmation), so evidence for the old hop doesn't carry over.
    func resetForNewStop(_ status: inout Status) {
        status.hasDepartedCurrentStop = false
        status.departedAt = nil
        status.signalGapSinceDeparture = false
        status.candidate = nil
    }

    // MARK: Estimate

    /// What can honestly be said about progress beyond the confirmed station.
    func estimate(journey: JourneyProgress, status: Status, now: Date) -> ProgressEstimate {
        guard let reference = status.lastAcceptedSampleAt ?? status.listeningSince else { return .waitingForFix }
        if now.timeIntervalSince(reference) > configuration.signalLostAfter {
            return .signalLost(since: reference)
        }
        guard status.lastAcceptedSampleAt != nil else { return .waitingForFix }
        if let candidate = status.candidate, candidate.stopIndex > journey.currentStopIndex {
            let required = candidate.stopIndex > journey.currentStopIndex + 1
                ? configuration.requiredSkipObservations
                : configuration.requiredObservations
            return .approaching(stopIndex: candidate.stopIndex, observations: candidate.observations, required: required)
        }
        return status.hasDepartedCurrentStop ? .leftConfirmedStop : .atConfirmedStop
    }

    private func record(_ assessment: Assessment, _ status: inout Status) -> Assessment {
        status.lastAssessment = assessment
        return assessment
    }
}
