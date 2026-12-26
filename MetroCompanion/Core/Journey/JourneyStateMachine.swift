//
//  JourneyStateMachine.swift
//  MetroCompanion
//

import Foundation

/// How a journey's progress is confirmed.
nonisolated enum TrackingMode: String, Codable, Hashable, Sendable {
    /// The rider confirms each arrival (default, and always available).
    case manual
    /// Arrivals are proposed from the phone's approximate location; the rider can still confirm manually.
    case location
}

/// Stored lifecycle status. The finer-grained `JourneyPhase` is derived from
/// this plus the position along the route.
nonisolated enum JourneyStatus: String, Codable, Hashable, Sendable {
    case readyToStart
    case inProgress
    case completed
    case cancelled

    var isTerminal: Bool { self == .completed || self == .cancelled }
}

/// The user-facing phase of a journey.
nonisolated enum JourneyPhase: Hashable, Sendable {
    /// A route exists but no journey has been created for it.
    case planned
    case readyToStart
    case inProgress
    /// The next stop is a line change.
    case approachingInterchange
    /// The next stop is the destination.
    case approachingDestination
    case completed
    case cancelled

    var isActive: Bool {
        switch self {
        case .inProgress, .approachingInterchange, .approachingDestination: true
        default: false
        }
    }
}

/// Something that happens to a journey.
nonisolated enum JourneyEvent: Hashable, Sendable {
    /// The rider has set off (first station confirmation or an explicit start).
    case start
    /// The rider is confirmed to be at `stopIndex`.
    case arrived(stopIndex: Int)
    /// Take back the last confirmation.
    case undo
    /// Abandon before reaching the destination.
    case cancel
}

nonisolated enum JourneyTransitionError: Error, Hashable, Sendable {
    case journeyIsOver(JourneyStatus)
    case alreadyStarted
    case notStarted
    case alreadyAtStop(Int)
    case cannotMoveBackwards(from: Int, to: Int)
    case stopOutOfRange(Int)
    case nothingToUndo
    case cannotCancelCompletedJourney
}

/// Pure transition rules, kept separate from storage and UI so they can be
/// tested exhaustively.
nonisolated enum JourneyStateMachine {
    nonisolated struct State: Hashable, Sendable {
        var status: JourneyStatus
        var currentStopIndex: Int
    }

    /// Applies `event` to `state` for a route with `stopCount` stops, or explains why it can't.
    static func transition(_ state: State, on event: JourneyEvent, stopCount: Int) throws(JourneyTransitionError) -> State {
        let lastIndex = stopCount - 1
        var next = state

        switch event {
        case .start:
            guard !state.status.isTerminal else { throw .journeyIsOver(state.status) }
            guard state.status == .readyToStart else { throw .alreadyStarted }
            next.status = .inProgress

        case .arrived(let stopIndex):
            guard !state.status.isTerminal else { throw .journeyIsOver(state.status) }
            guard (0...lastIndex).contains(stopIndex) else { throw .stopOutOfRange(stopIndex) }
            guard stopIndex != state.currentStopIndex else { throw .alreadyAtStop(stopIndex) }
            guard stopIndex > state.currentStopIndex else { throw .cannotMoveBackwards(from: state.currentStopIndex, to: stopIndex) }
            next.currentStopIndex = stopIndex
            next.status = stopIndex == lastIndex ? .completed : .inProgress

        case .undo:
            // Allowed after completion (a mis-tapped final arrival), never after cancellation.
            guard state.status != .cancelled else { throw .journeyIsOver(.cancelled) }
            guard state.status != .readyToStart else { throw .notStarted }
            guard state.currentStopIndex > 0 else { throw .nothingToUndo }
            next.currentStopIndex -= 1
            next.status = next.currentStopIndex == 0 ? .readyToStart : .inProgress

        case .cancel:
            switch state.status {
            case .completed: throw .cannotCancelCompletedJourney
            case .cancelled: throw .journeyIsOver(.cancelled)
            case .readyToStart, .inProgress: next.status = .cancelled
            }
        }
        return next
    }

    /// The phase shown to the user for a given state.
    static func phase(for state: State, nextStopRole: RouteStop.Role?) -> JourneyPhase {
        switch state.status {
        case .readyToStart: return .readyToStart
        case .completed: return .completed
        case .cancelled: return .cancelled
        case .inProgress:
            switch nextStopRole {
            case .interchange: return .approachingInterchange
            case .destination: return .approachingDestination
            default: return .inProgress
            }
        }
    }
}
