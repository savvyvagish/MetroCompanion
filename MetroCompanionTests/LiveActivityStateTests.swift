//
//  LiveActivityStateTests.swift
//  MetroCompanionTests
//

import Foundation
import Testing
@testable import MetroCompanion

@MainActor
struct LiveActivityStateTests {
    let route = try! GraphRoutePlanner().route(from: "patel-chowk", to: "barakhamba-road", in: DemoNetworkData.network)

    @Test func secondaryLineShowsNextStationThenChangeHere() {
        var journey = JourneyProgress(route: route, isDemo: true)
        var state = journey.activityState
        #expect(state.changeAtCurrentStation == false)
        #expect(state.secondaryLine == "Next · Rajiv Chowk · change")
        #expect(state.upcomingChangeHint == "Change at Rajiv Chowk for Blue Line")

        journey.confirmArrivalAtNextStop()
        state = journey.activityState
        #expect(state.changeAtCurrentStation == true)
        #expect(state.secondaryLine == "Change here for Blue Line")
        #expect(state.upcomingChangeHint == nil)

        journey.confirmArrivalAtNextStop()
        state = journey.activityState
        #expect(state.secondaryLine == nil)
        #expect(state.upcomingChangeHint == nil)
    }

    @Test func contentEncodedBeforeNewFieldStillDecodes() throws {
        // A payload from the previous ContentState shape, without changeAtCurrentStation.
        let legacy = """
        {"currentStationName":"Green Park","nextStationName":"AIIMS","remainingStops":11,"lineName":"Yellow Line",
         "lineShortName":"Yellow","lineColorHex":"#F2C200","progress":0.08,
         "interchangeHint":"Change at Rajiv Chowk for Blue Line","hasArrived":false}
        """
        let state = try JSONDecoder().decode(MetroJourneyAttributes.ContentState.self, from: Data(legacy.utf8))
        #expect(state.changeAtCurrentStation == nil)
        #expect(state.secondaryLine == "Next · AIIMS")
        #expect(state.upcomingChangeHint == "Change at Rajiv Chowk for Blue Line")
    }

    @Test func remainingStopsUnitIsSingularForOne() {
        var journey = JourneyProgress(route: route, isDemo: true)
        journey.confirmArrivalAtNextStop()
        #expect(journey.activityState.remainingStops == 1)
        #expect(journey.activityState.remainingStopsText == "stop")
    }
}
