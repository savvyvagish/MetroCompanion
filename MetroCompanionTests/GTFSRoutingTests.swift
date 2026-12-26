//
//  GTFSRoutingTests.swift
//  MetroCompanionTests
//

import Foundation
import Testing
@testable import MetroCompanion

@MainActor
struct GTFSRoutingTests {
    let network = GTFSFixture.data.network
    let planner = GraphRoutePlanner()
    func id(_ name: String) -> Station.ID { GTFSFixture.stationID(named: name) }

    // MARK: Network shape

    @Test func linesAreGroupedByFamilyNotRouteDirection() {
        #expect(Set(network.lines.map(\.id)) == ["red", "yellow", "blue", "green", "violet", "pink", "magenta", "gray", "orange/airport", "rapid", "aqua"])
        #expect(network.line("yellow")?.name == "Yellow Line")
        #expect(network.line("orange/airport")?.name == "Orange/Airport Line")
        // Each of the 36 directional routes contributes one stop pattern.
        #expect(network.sequences.count == 36)
    }

    @Test func interchangesShareOneStation() throws {
        let kashmereGate = try #require(network.station(id("Kashmere Gate")))
        #expect(kashmereGate.lineIDs == ["red", "violet", "yellow"])
        #expect(network.stations.filter(\.isInterchange).count == 23)
        // One station per stop_id; names are not duplicated across platforms/directions.
        #expect(Set(network.stations.map(\.name)).count == network.stations.count)
    }

    @Test func onlyTheAquaBlueWalkIsInferred() {
        #expect(network.transfers.count == 1)
        let transfer = network.transfers[0]
        #expect(transfer.isInferred)
        #expect(Set([transfer.from, transfer.to]) == [id("Noida Sec-52"), id("Noida Sector 51")])
        #expect((280...310).contains(transfer.distanceMeters))
    }

    // MARK: Connectivity

    @Test func everyStationIsReachableFromRajivChowk() {
        let origin = id("Rajiv Chowk")
        let unreachable = network.stations.filter { station in
            station.id != origin && (try? planner.route(from: origin, to: station.id, in: network)) == nil
        }
        #expect(unreachable.isEmpty, "Unreachable: \(unreachable.map(\.name))")
    }

    @Test func withoutInferredTransfersAquaIsDisconnected() throws {
        var builder = GTFSNetworkBuilder()
        builder.inferWalkingTransfers = false
        let isolated = builder.build(from: GTFSFixture.feed).network
        #expect(throws: RoutePlanningError.noRoute) {
            try planner.route(from: id("Rajiv Chowk"), to: id("Noida Sector 142"), in: isolated)
        }
    }

    // MARK: Routes and transfers

    @Test func singleLineRoute() throws {
        let route = try planner.route(from: id("Rithala"), to: id("Dilshad Garden"), in: network)
        #expect(route.lines.map(\.id) == ["red"])
        #expect(route.numberOfStops == 20)
        #expect(route.numberOfChanges == 0)
    }

    @Test func redToYellowChangesAtKashmereGate() throws {
        let route = try planner.route(from: id("Tis Hazari"), to: id("Chandni Chowk"), in: network)
        #expect(route.lines.map(\.id) == ["red", "yellow"])
        #expect(route.interchanges.map(\.station.name) == ["Kashmere Gate"])
        #expect(route.numberOfStops == 2)
    }

    @Test func prefersShorterPathThroughAThirdLine() throws {
        // Red → Pink → Yellow (13 stops, 2 changes) beats Red → Yellow via Kashmere Gate (23 stops).
        let route = try planner.route(from: id("Rithala"), to: id("Samaypur Badli"), in: network)
        #expect(route.lines.map(\.id) == ["red", "pink", "yellow"])
        #expect(route.interchanges.map(\.station.name) == ["Netaji Subash Place", "Azadpur"])
    }

    @Test func branchesOfOneLineAreNotInterchanges() throws {
        // Yellow has three overlapping GTFS routes (Y_HS, Y_QV, Y_HQ); riding through is one line.
        let route = try planner.route(from: id("Vishwavidyalaya"), to: id("Huda City Centre"), in: network)
        #expect(route.lines.map(\.id) == ["yellow"])
    }

    @Test func walkingTransferToAquaLine() throws {
        let route = try planner.route(from: id("Rajiv Chowk"), to: id("Noida Sector 142"), in: network)
        #expect(route.hasWalkingTransfer)
        #expect(route.lines.map(\.id) == ["blue", "aqua"])
        #expect(route.numberOfChanges == 1)
        let walk = try #require(route.legs.first { $0.line.isWalking })
        #expect(walk.stations.map(\.name) == ["Noida Sec-52", "Noida Sector 51"])
    }

    @Test func journeyProgressHintMentionsWalk() throws {
        let route = try planner.route(from: id("Rajiv Chowk"), to: id("Noida Sector 142"), in: network)
        var journey = JourneyProgress(route: route, isDemo: true)
        #expect(journey.interchangeHint == "Walk from Noida Sec-52 to Noida Sector 51")
        while !journey.currentStop.line.isWalking, journey.confirmArrivalAtNextStop() {}
        #expect(journey.currentStop.station.name == "Noida Sec-52")
        #expect(journey.interchangeHint == "Walk to Noida Sector 51")
        journey.confirmArrivalAtNextStop()
        #expect(journey.currentLine.id == "aqua")
    }
}
