//
//  GraphRoutePlannerTests.swift
//  MetroCompanionTests
//

import Foundation
import Testing
@testable import MetroCompanion

@MainActor
struct GraphRoutePlannerTests {
    let network = DemoNetworkData.network
    let planner = GraphRoutePlanner()

    @Test func demoNetworkIsValidAndLabelledDemo() throws {
        try network.validate()
        #expect(network.source.isDemo)
        #expect(network.station("rajiv-chowk")?.isInterchange == true)
    }

    @Test func singleLineRouteHasNoInterchange() throws {
        let route = try planner.route(from: "kashmere-gate", to: "rajiv-chowk", in: network)
        #expect(route.legs.count == 1)
        #expect(route.legs[0].line.id == "yellow")
        #expect(route.numberOfStops == 4)
        #expect(route.interchanges.isEmpty)
        #expect(route.stops.first?.role == .origin)
        #expect(route.stops.last?.role == .destination)
    }

    @Test func routeIsSymmetricInLength() throws {
        let forward = try planner.route(from: "hauz-khas", to: "karol-bagh", in: network)
        let backward = try planner.route(from: "karol-bagh", to: "hauz-khas", in: network)
        #expect(forward.numberOfStops == backward.numberOfStops)
        #expect(forward.stops.map(\.station.id) == backward.stops.reversed().map(\.station.id))
    }

    @Test func crossLineRouteChangesAtInterchange() throws {
        let route = try planner.route(from: "hauz-khas", to: "karol-bagh", in: network)
        #expect(route.legs.map(\.line.id) == ["yellow", "blue"])
        let interchange = try #require(route.interchanges.first)
        #expect(interchange.station.id == "rajiv-chowk")
        #expect(interchange.arrivingLine?.id == "yellow")
        #expect(interchange.line.id == "blue")
        // The interchange station appears once in the flattened sequence.
        #expect(route.stops.filter { $0.station.id == "rajiv-chowk" }.count == 1)
    }

    @Test func prefersFewerInterchangesWhenStopsAreClose() throws {
        // Kashmere Gate → Central Secretariat is direct on both Yellow and Violet.
        let route = try planner.route(from: "kashmere-gate", to: "central-secretariat", in: network)
        #expect(route.interchanges.isEmpty)
    }

    @Test func rejectsSameStation() {
        #expect(throws: RoutePlanningError.sameStation) {
            try planner.route(from: "ito", to: "ito", in: network)
        }
    }

    @Test func rejectsUnknownStation() {
        #expect(throws: RoutePlanningError.unknownStation("nowhere")) {
            try planner.route(from: "nowhere", to: "ito", in: network)
        }
    }

    @Test func reportsNoRouteForDisconnectedStations() {
        let island = MetroLine(id: "island", name: "Island Line", shortName: "Island", colorHex: "#888888")
        let disconnected = MetroNetwork(
            source: .demo(note: "test"),
            lines: [DemoNetworkData.yellow, island],
            stations: [
                Station(id: "a", name: "A", lineIDs: ["yellow"]),
                Station(id: "b", name: "B", lineIDs: ["yellow"]),
                Station(id: "c", name: "C", lineIDs: ["island"]),
                Station(id: "d", name: "D", lineIDs: ["island"]),
            ],
            sequences: [
                LineSequence(lineID: "yellow", stationIDs: ["a", "b"]),
                LineSequence(lineID: "island", stationIDs: ["c", "d"]),
            ]
        )
        #expect(throws: RoutePlanningError.noRoute) {
            try planner.route(from: "a", to: "d", in: disconnected)
        }
    }

    @Test func estimateUsesStatedAssumptions() throws {
        let route = try planner.route(from: "hauz-khas", to: "karol-bagh", in: network)
        let estimate = JourneyEstimate(minutesPerStop: 2, minutesPerInterchange: 5)
        #expect(estimate.minutes(for: route) == route.numberOfStops * 2 + 5)
    }

    @Test func networkRoundTripsThroughJSON() throws {
        let data = try JSONEncoder().encode(network)
        let decoded = try JSONDecoder().decode(MetroNetwork.self, from: data)
        #expect(decoded == network)
        #expect(decoded.station("mandi-house")?.lineIDs.sorted() == ["blue", "violet"])
    }

    @Test func validationCatchesStationLineMismatch() {
        let broken = MetroNetwork(
            source: .demo(note: "test"),
            lines: [DemoNetworkData.yellow],
            stations: [Station(id: "a", name: "A", lineIDs: [])],
            sequences: [LineSequence(lineID: "yellow", stationIDs: ["a"])]
        )
        #expect(throws: MetroNetwork.ValidationError.stationLineMismatch("a", "yellow")) {
            try broken.validate()
        }
    }
}
