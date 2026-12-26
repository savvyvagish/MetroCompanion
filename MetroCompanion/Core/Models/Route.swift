//
//  Route.swift
//  MetroCompanion
//

import Foundation

/// A continuous ride on one line, inclusive of the boarding and alighting stations.
nonisolated struct RouteLeg: Hashable, Codable, Sendable {
    let line: MetroLine
    let stations: [Station]
}

/// A single station in a route's ordered sequence.
nonisolated struct RouteStop: Identifiable, Hashable, Codable, Sendable {
    enum Role: String, Hashable, Codable, Sendable {
        case origin, intermediate, interchange, destination
    }

    /// Position in `Route.stops`.
    let index: Int
    let station: Station
    let role: Role
    /// The line the rider is on when leaving this stop (for the destination, the arriving line).
    let line: MetroLine
    /// For interchange stops, the line the rider arrives on.
    let arrivingLine: MetroLine?

    var id: Int { index }
}

/// An ordered journey through the network, made of one or more legs.
nonisolated struct Route: Identifiable, Hashable, Codable, Sendable {
    enum ValidationError: Error, Equatable {
        case noLegs
        case legTooShort
        case disconnectedLegs
    }

    let legs: [RouteLeg]
    let stops: [RouteStop]

    init(legs: [RouteLeg]) throws {
        guard !legs.isEmpty else { throw ValidationError.noLegs }
        guard legs.allSatisfy({ $0.stations.count >= 2 }) else { throw ValidationError.legTooShort }
        for (previous, next) in zip(legs, legs.dropFirst()) where previous.stations.last != next.stations.first {
            throw ValidationError.disconnectedLegs
        }
        self.legs = legs
        self.stops = Self.flatten(legs)
    }

    var id: String { stops.map(\.station.id).joined(separator: ">") + "|" + legs.map(\.line.id).joined(separator: ">") }
    var origin: Station { stops[0].station }
    var destination: Station { stops[stops.count - 1].station }

    /// Number of station-to-station hops.
    var numberOfStops: Int { stops.count - 1 }
    var interchanges: [RouteStop] { stops.filter { $0.role == .interchange } }
    /// Train lines ridden, excluding walking legs.
    var lines: [MetroLine] { legs.map(\.line).filter { !$0.isWalking } }
    /// Number of times the rider boards a different train; a walk between stations is part of one change.
    var numberOfChanges: Int { max(lines.count - 1, 0) }
    var hasWalkingTransfer: Bool { legs.contains { $0.line.isWalking } }

    /// The remainder of the route starting at `stopIndex`, or `nil` at (or past) the destination.
    /// Stop indices in the result start again at 0; add `stopIndex` to map them back.
    func suffix(from stopIndex: Int) -> Route? {
        guard stopIndex >= 0, stopIndex < stops.count - 1 else { return nil }
        if stopIndex == 0 { return self }
        var remaining: [RouteLeg] = []
        var legStart = 0
        for leg in legs {
            let legEnd = legStart + leg.stations.count - 1
            if legEnd > stopIndex {
                let from = max(stopIndex, legStart) - legStart
                remaining.append(RouteLeg(line: leg.line, stations: Array(leg.stations[from...])))
            }
            legStart = legEnd
        }
        return try? Route(legs: remaining)
    }

    private static func flatten(_ legs: [RouteLeg]) -> [RouteStop] {
        var stops: [RouteStop] = []
        for (legIndex, leg) in legs.enumerated() {
            let isLastLeg = legIndex == legs.count - 1
            // Every leg after the first starts at the previous leg's last station, already added.
            let stations = legIndex == 0 ? leg.stations[...] : leg.stations.dropFirst()
            for (offset, station) in stations.enumerated() {
                let isLegEnd = offset == stations.count - 1
                let index = stops.count
                if index == 0 {
                    stops.append(RouteStop(index: 0, station: station, role: .origin, line: leg.line, arrivingLine: nil))
                } else if isLegEnd && isLastLeg {
                    stops.append(RouteStop(index: index, station: station, role: .destination, line: leg.line, arrivingLine: nil))
                } else if isLegEnd {
                    let nextLine = legs[legIndex + 1].line
                    stops.append(RouteStop(index: index, station: station, role: .interchange, line: nextLine, arrivingLine: leg.line))
                } else {
                    stops.append(RouteStop(index: index, station: station, role: .intermediate, line: leg.line, arrivingLine: nil))
                }
            }
        }
        return stops
    }
}
