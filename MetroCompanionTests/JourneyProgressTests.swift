//
//  JourneyProgressTests.swift
//  MetroCompanionTests
//

import Foundation
import Testing
@testable import MetroCompanion

@MainActor
struct JourneyProgressTests {
    // Patel Chowk → Rajiv Chowk (change Yellow→Blue) → Barakhamba Road: 2 stops.
    let route = try! GraphRoutePlanner().route(from: "patel-chowk", to: "barakhamba-road", in: DemoNetworkData.network)

    @Test func startsReadyAtOrigin() {
        let journey = JourneyProgress(route: route, isDemo: true)
        #expect(journey.phase == .readyToStart)
        #expect(journey.currentStop.station.id == "patel-chowk")
        #expect(journey.nextStop?.station.id == "rajiv-chowk")
        #expect(journey.remainingStops == 2)
        #expect(journey.fractionComplete == 0)
        #expect(!journey.hasArrived)
        #expect(!journey.canUndo)
        #expect(journey.trackingMode == .manual)
    }

    @Test func manualProgressionThroughInterchangeToCompletion() {
        var journey = JourneyProgress(route: route, isDemo: true)
        do { let ok = journey.confirmArrivalAtNextStop(); #expect(ok) }
        #expect(journey.phase == .approachingDestination) // at Rajiv Chowk; the next stop is the destination
        #expect(journey.currentStop.role == .interchange)
        #expect(journey.currentLine.id == "blue")
        #expect(journey.remainingStops == 1)
        #expect(journey.arrivals.map(\.stopIndex) == [1])

        do { let ok = journey.confirmArrivalAtNextStop(); #expect(ok) }
        #expect(journey.hasArrived)
        #expect(journey.phase == .completed)
        #expect(journey.nextStop == nil)
        #expect(journey.remainingStops == 0)
        #expect(journey.fractionComplete == 1)
        #expect(journey.arrivals.map(\.stopIndex) == [1, 2])
    }

    @Test func approachingInterchangePhase() throws {
        let longer = try GraphRoutePlanner().route(from: "kashmere-gate", to: "barakhamba-road", in: DemoNetworkData.network)
        var journey = JourneyProgress(route: longer, isDemo: true)
        let interchangeIndex = try #require(longer.interchanges.first?.index)
        journey.confirmArrival(atStopIndex: interchangeIndex - 1)
        #expect(journey.phase == .approachingInterchange)
        journey.confirmArrivalAtNextStop()
        #expect(journey.currentStop.role == .interchange)
        #expect(journey.phase == .approachingDestination)
    }

    @Test func duplicateAndBackwardsConfirmationsAreSuppressed() {
        var journey = JourneyProgress(route: route, isDemo: true)
        journey.confirmArrivalAtNextStop()
        let snapshot = journey
        do { let ok = journey.confirmArrival(atStopIndex: 1); #expect(!ok) } // same stop again
        do { let ok = journey.confirmArrival(atStopIndex: 0); #expect(!ok) } // backwards
        do { let ok = journey.confirmArrival(atStopIndex: 99); #expect(!ok) } // out of range
        #expect(journey == snapshot)
    }

    @Test func catchingUpSkipsStops() {
        var journey = JourneyProgress(route: route, isDemo: true)
        do { let ok = journey.confirmArrival(atStopIndex: 2); #expect(ok) }
        #expect(journey.hasArrived)
        #expect(journey.arrivals.map(\.stopIndex) == [2])
    }

    @Test func undoRewindsOneConfirmationAndIsBounded() {
        var journey = JourneyProgress(route: route, isDemo: true)
        do { let ok = journey.undoLastArrival(); #expect(!ok) }
        journey.confirmArrivalAtNextStop()
        journey.confirmArrivalAtNextStop()
        #expect(journey.hasArrived)
        do { let ok = journey.undoLastArrival(); #expect(ok) }
        #expect(!journey.hasArrived)
        #expect(journey.currentStopIndex == 1)
        #expect(journey.arrivals.count == 1)
        do { let ok = journey.undoLastArrival(); #expect(ok) }
        #expect(journey.phase == .readyToStart)
        do { let ok = journey.undoLastArrival(); #expect(!ok) }
    }

    @Test func cancelIsTerminal() throws {
        var journey = JourneyProgress(route: route, isDemo: true)
        journey.confirmArrivalAtNextStop()
        try journey.cancel()
        #expect(journey.phase == .cancelled)
        #expect(journey.isOver)
        do { let ok = journey.confirmArrivalAtNextStop(); #expect(!ok) }
        do { let ok = journey.undoLastArrival(); #expect(!ok) }
        #expect(throws: JourneyTransitionError.journeyIsOver(.cancelled)) { try journey.cancel() }
    }

    @Test func arrivalsRecordSourceAndTime() {
        var journey = JourneyProgress(route: route, isDemo: true, trackingMode: .location)
        let when = Date(timeIntervalSince1970: 1_000)
        journey.confirmArrivalAtNextStop(at: when) // inherits the tracking mode
        journey.confirmArrivalAtNextStop(at: when.addingTimeInterval(60), source: .manual)
        #expect(journey.arrivals.map(\.source) == [.location, .manual])
        #expect(journey.arrivals.map(\.confirmedAt) == [when, when.addingTimeInterval(60)])
    }

    @Test func activityStateMirrorsProgress() {
        var journey = JourneyProgress(route: route, isDemo: true)
        var state = journey.activityState
        #expect(state.currentStationName == "Patel Chowk")
        #expect(state.nextStationName == "Rajiv Chowk")
        #expect(state.remainingStops == 2)
        #expect(state.lineName == "Yellow Line")
        #expect(state.interchangeHint == "Change at Rajiv Chowk for Blue Line")
        #expect(state.currentStopIndex == 0)
        #expect(state.nextStopIndex == 1)
        #expect(state.nextStopIsInterchange == true)
        #expect(state.secondaryLine == "Next · Rajiv Chowk · change")
        #expect(!state.hasArrived)

        journey.confirmArrivalAtNextStop()
        state = journey.activityState
        #expect(state.interchangeHint == "Change here for Blue Line")
        #expect(state.secondaryLine == "Change here for Blue Line")
        #expect(state.lineShortName == "Blue")
        #expect(state.nextStopIsDestination)

        journey.confirmArrivalAtNextStop()
        state = journey.activityState
        #expect(state.hasArrived)
        #expect(state.nextStationName == nil)
        #expect(state.secondaryLine == nil)
        #expect(state.progress == 1)
    }

    @Test func attributesCarryDemoFlagAndJourneyID() {
        let journey = JourneyProgress(route: route, isDemo: true)
        let attributes = journey.activityAttributes
        #expect(attributes.isDemo)
        #expect(attributes.journeyID == journey.id.uuidString)
        #expect(attributes.originName == "Patel Chowk")
        #expect(attributes.destinationName == "Barakhamba Road")
    }

    @Test func journeyPersistsThroughUserDefaultsStore() throws {
        let defaults = try #require(UserDefaults(suiteName: "JourneyProgressTests-\(UUID())"))
        let store = UserDefaultsJourneyStore(defaults: defaults)
        var journey = JourneyProgress(route: route, isDemo: true, trackingMode: .location)
        journey.confirmArrivalAtNextStop()
        store.save(journey)
        #expect(store.load() == journey)
        #expect(store.load()?.status == .inProgress)
        store.clear()
        #expect(store.load() == nil)
    }
}
