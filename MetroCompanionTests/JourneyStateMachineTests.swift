//
//  JourneyStateMachineTests.swift
//  MetroCompanionTests
//

import Foundation
import Testing
@testable import MetroCompanion

@MainActor
struct JourneyStateMachineTests {
    typealias State = JourneyStateMachine.State
    let stops = 5 // indices 0...4

    private func run(_ state: State, _ event: JourneyEvent) throws(JourneyTransitionError) -> State {
        try JourneyStateMachine.transition(state, on: event, stopCount: stops)
    }

    @Test func validLifecycle() throws {
        var s = State(status: .readyToStart, currentStopIndex: 0)
        s = try run(s, .start)
        #expect(s == State(status: .inProgress, currentStopIndex: 0))
        s = try run(s, .arrived(stopIndex: 1))
        s = try run(s, .arrived(stopIndex: 2))
        #expect(s == State(status: .inProgress, currentStopIndex: 2))
        s = try run(s, .arrived(stopIndex: 4))
        #expect(s == State(status: .completed, currentStopIndex: 4))
    }

    @Test func arrivingAtLastStopCompletes_andCompletedCannotBeCancelledOrAdvanced() throws {
        let completed = try run(State(status: .inProgress, currentStopIndex: 3), .arrived(stopIndex: 4))
        #expect(completed.status == .completed)
        #expect(throws: JourneyTransitionError.cannotCancelCompletedJourney) { try run(completed, .cancel) }
        #expect(throws: JourneyTransitionError.journeyIsOver(.completed)) { try run(completed, .arrived(stopIndex: 4)) }
        #expect(throws: JourneyTransitionError.journeyIsOver(.completed)) { try run(completed, .start) }
    }

    @Test func undoAfterCompletionReopensJourney() throws {
        let completed = State(status: .completed, currentStopIndex: 4)
        let reopened = try run(completed, .undo)
        #expect(reopened == State(status: .inProgress, currentStopIndex: 3))
    }

    @Test func undoBackToOriginReturnsToReady() throws {
        let s = try run(State(status: .inProgress, currentStopIndex: 1), .undo)
        #expect(s == State(status: .readyToStart, currentStopIndex: 0))
        #expect(throws: JourneyTransitionError.notStarted) { try run(s, .undo) }
    }

    @Test func invalidTransitions() {
        let ready = State(status: .readyToStart, currentStopIndex: 0)
        let moving = State(status: .inProgress, currentStopIndex: 2)
        let cancelled = State(status: .cancelled, currentStopIndex: 2)

        #expect(throws: JourneyTransitionError.alreadyStarted) { try run(moving, .start) }
        #expect(throws: JourneyTransitionError.alreadyAtStop(2)) { try run(moving, .arrived(stopIndex: 2)) }
        #expect(throws: JourneyTransitionError.cannotMoveBackwards(from: 2, to: 1)) { try run(moving, .arrived(stopIndex: 1)) }
        #expect(throws: JourneyTransitionError.stopOutOfRange(5)) { try run(moving, .arrived(stopIndex: 5)) }
        #expect(throws: JourneyTransitionError.stopOutOfRange(-1)) { try run(moving, .arrived(stopIndex: -1)) }
        #expect(throws: JourneyTransitionError.notStarted) { try run(ready, .undo) }
        #expect(throws: JourneyTransitionError.journeyIsOver(.cancelled)) { try run(cancelled, .arrived(stopIndex: 3)) }
        #expect(throws: JourneyTransitionError.journeyIsOver(.cancelled)) { try run(cancelled, .undo) }
        #expect(throws: JourneyTransitionError.journeyIsOver(.cancelled)) { try run(cancelled, .cancel) }
    }

    @Test func cancelFromReadyOrInProgress() throws {
        #expect(try run(State(status: .readyToStart, currentStopIndex: 0), .cancel).status == .cancelled)
        #expect(try run(State(status: .inProgress, currentStopIndex: 3), .cancel).status == .cancelled)
    }

    @Test func phasesFollowNextStopRole() {
        func phase(_ status: JourneyStatus, _ role: RouteStop.Role?) -> JourneyPhase {
            JourneyStateMachine.phase(for: State(status: status, currentStopIndex: 1), nextStopRole: role)
        }
        #expect(phase(.readyToStart, .intermediate) == .readyToStart)
        #expect(phase(.inProgress, .intermediate) == .inProgress)
        #expect(phase(.inProgress, .interchange) == .approachingInterchange)
        #expect(phase(.inProgress, .destination) == .approachingDestination)
        #expect(phase(.completed, nil) == .completed)
        #expect(phase(.cancelled, .intermediate) == .cancelled)
    }
}
