//
//  RoutePlanner.swift
//  MetroCompanion
//

import Foundation

nonisolated enum RoutePlanningError: Error, Equatable, Sendable {
    case sameStation
    case unknownStation(Station.ID)
    case noRoute

    var message: String {
        switch self {
        case .sameStation: "Origin and destination are the same station."
        case .unknownStation: "That station isn't in the loaded network data."
        case .noRoute: "No route found between these stations in the loaded network data."
        }
    }
}

nonisolated protocol RoutePlanner: Sendable {
    func route(from origin: Station.ID, to destination: Station.ID, in network: MetroNetwork) throws(RoutePlanningError) -> Route
}

/// Shortest path over the static station graph (no timetables).
///
/// Minimises stops plus a fixed penalty per line change, and can use walking
/// transfers between distinct stations. It ignores service days, frequencies,
/// closures and real interchange walking times; `TimetablePlanner` handles
/// scheduled trips.
nonisolated struct GraphRoutePlanner: RoutePlanner {
    /// Cost of changing lines, measured in equivalent stops.
    var interchangePenalty = 4
    /// Extra cost of a walking transfer on top of the interchange penalty, per minute walked.
    var walkingPenaltyPerMinute = 1

    private struct Node: Hashable {
        let station: Station.ID
        let line: MetroLine.ID
    }

    private enum Edge {
        case ride, change, walk
    }

    func route(from origin: Station.ID, to destination: Station.ID, in network: MetroNetwork) throws(RoutePlanningError) -> Route {
        guard let originStation = network.station(origin) else { throw .unknownStation(origin) }
        guard network.station(destination) != nil else { throw .unknownStation(destination) }
        guard origin != destination else { throw .sameStation }

        let adjacency = Self.adjacency(of: network)

        // Dijkstra over (station, line) nodes. The graph is small, so a linear scan for the minimum is fine.
        var cost: [Node: Int] = [:]
        var previous: [Node: (node: Node, edge: Edge)] = [:]
        var frontier: [Node] = []
        for lineID in originStation.lineIDs {
            let node = Node(station: origin, line: lineID)
            cost[node] = 0
            frontier.append(node)
        }
        var settled = Set<Node>()
        var goal: Node?

        while let index = frontier.indices.min(by: { cost[frontier[$0]]! < cost[frontier[$1]]! }) {
            let node = frontier.remove(at: index)
            guard settled.insert(node).inserted else { continue }
            if node.station == destination {
                goal = node
                break
            }
            var neighbours = adjacency[node, default: []].map { ($0, 1, Edge.ride) }
            for lineID in network.station(node.station)?.lineIDs ?? [] where lineID != node.line {
                neighbours.append((Node(station: node.station, line: lineID), interchangePenalty, .change))
            }
            for transfer in network.transfers(from: node.station) {
                let walkCost = interchangePenalty + walkingPenaltyPerMinute * Int((Double(transfer.walkingSeconds) / 60).rounded(.up))
                for lineID in network.station(transfer.to)?.lineIDs ?? [] {
                    neighbours.append((Node(station: transfer.to, line: lineID), walkCost, .walk))
                }
            }
            for (next, step, edge) in neighbours where !settled.contains(next) {
                let candidate = cost[node]! + step
                if candidate < cost[next, default: .max] {
                    cost[next] = candidate
                    previous[next] = (node, edge)
                    frontier.append(next)
                }
            }
        }

        guard let goal else { throw .noRoute }
        var path: [(node: Node, edge: Edge?)] = [(goal, nil)]
        while let prior = previous[path[0].node] {
            path[0].edge = prior.edge
            path.insert((prior.node, nil), at: 0)
        }
        return try buildRoute(path: path, network: network)
    }

    /// `path[i].edge` is the edge used to arrive at `path[i].node`.
    private func buildRoute(path: [(node: Node, edge: Edge?)], network: MetroNetwork) throws(RoutePlanningError) -> Route {
        // Group consecutive nodes by line; a change at a station starts a new leg there,
        // and a walk becomes its own two-station leg.
        var legs: [RouteLeg] = []
        var currentLine = path[0].node.line
        var currentStations: [Station.ID] = []
        for (node, edge) in path {
            if edge == .walk, let walkStart = currentStations.last {
                if currentStations.count >= 2 { legs.append(try leg(currentLine, currentStations, network)) }
                legs.append(RouteLeg(line: .walking, stations: [try station(walkStart, network), try station(node.station, network)]))
                currentLine = node.line
                currentStations = [node.station]
                continue
            }
            if node.line != currentLine {
                if currentStations.count >= 2 { legs.append(try leg(currentLine, currentStations, network)) }
                currentLine = node.line
                currentStations = [currentStations.last!]
            }
            if currentStations.last != node.station { currentStations.append(node.station) }
        }
        if currentStations.count >= 2 { legs.append(try leg(currentLine, currentStations, network)) }
        do {
            return try Route(legs: legs)
        } catch {
            throw .noRoute
        }
    }

    private func leg(_ lineID: MetroLine.ID, _ stationIDs: [Station.ID], _ network: MetroNetwork) throws(RoutePlanningError) -> RouteLeg {
        guard let line = network.line(lineID) else { throw .noRoute }
        let stations = try stationIDs.map { id throws(RoutePlanningError) in try station(id, network) }
        return RouteLeg(line: line, stations: stations)
    }

    private func station(_ id: Station.ID, _ network: MetroNetwork) throws(RoutePlanningError) -> Station {
        guard let station = network.station(id) else { throw .unknownStation(id) }
        return station
    }

    private static func adjacency(of network: MetroNetwork) -> [Node: [Node]] {
        var result: [Node: [Node]] = [:]
        for sequence in network.sequences {
            for (a, b) in zip(sequence.stationIDs, sequence.stationIDs.dropFirst()) {
                let nodeA = Node(station: a, line: sequence.lineID)
                let nodeB = Node(station: b, line: sequence.lineID)
                result[nodeA, default: []].append(nodeB)
                result[nodeB, default: []].append(nodeA)
            }
        }
        return result
    }
}
