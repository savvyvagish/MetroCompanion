//
//  JourneyProgress.swift
//  MetroCompanion
//

import Foundation

/// Where the rider is along a route and how the journey is going.
///
/// Position only changes through explicit confirmations (`confirmArrival`),
/// whether the rider tapped them or an approximate location match proposed
/// them. Nothing here reflects a train's real position.
nonisolated struct JourneyProgress: Identifiable, Hashable, Codable, Sendable {
    nonisolated struct Arrival: Hashable, Codable, Sendable {
        let stopIndex: Int
        let confirmedAt: Date
        let source: TrackingMode
    }

    let id: UUID
    let route: Route
    let startedAt: Date
    /// True when the station data itself is a demo sample rather than official data.
    let isDemo: Bool
    private(set) var status: JourneyStatus
    private(set) var currentStopIndex: Int
    private(set) var trackingMode: TrackingMode
    /// Every confirmation in order, newest last. Undo removes the last entry.
    private(set) var arrivals: [Arrival]
    /// The ETA plan from the last confirmed checkpoint, kept with the journey so it
    /// survives backgrounding and relaunch. Optional so older saved journeys still load.
    private(set) var timing: JourneyTimingPlan?
    /// The plan the journey started with (the initial total estimate), restored if
    /// every confirmation is undone.
    private(set) var initialTiming: JourneyTimingPlan?

    init(route: Route, isDemo: Bool, trackingMode: TrackingMode = .manual, timing: JourneyTimingPlan? = nil, id: UUID = UUID(), startedAt: Date = .now) {
        self.id = id
        self.route = route
        self.isDemo = isDemo
        self.startedAt = startedAt
        self.status = .readyToStart
        self.currentStopIndex = 0
        self.trackingMode = trackingMode
        self.arrivals = []
        self.timing = timing
        self.initialTiming = timing
    }

    /// The timing snapshot for `now`, or nil without a plan.
    func timingSnapshot(at now: Date) -> JourneyTimingSnapshot? {
        timing.map { JourneyTimingSnapshot.evaluate(plan: $0, journey: self, now: now) }
    }

    mutating func setTiming(_ plan: JourneyTimingPlan?) {
        timing = plan
    }

    // MARK: Position

    var currentStop: RouteStop { route.stops[currentStopIndex] }

    var nextStop: RouteStop? {
        let next = currentStopIndex + 1
        return next < route.stops.count ? route.stops[next] : nil
    }

    var remainingStops: Int { route.numberOfStops - currentStopIndex }
    var hasArrived: Bool { status == .completed }
    var canUndo: Bool { (try? applying(.undo)) != nil }
    var isOver: Bool { status.isTerminal }

    /// 0...1 fraction of stops travelled.
    var fractionComplete: Double {
        guard route.numberOfStops > 0 else { return 1 }
        return Double(currentStopIndex) / Double(route.numberOfStops)
    }

    /// The line the rider is currently on (or changing to, at an interchange).
    var currentLine: MetroLine { currentStop.line }

    /// The next interchange at or after the current stop, if any.
    var upcomingInterchange: RouteStop? {
        route.stops[currentStopIndex...].first { $0.role == .interchange }
    }

    var phase: JourneyPhase {
        JourneyStateMachine.phase(for: machineState, nextStopRole: nextStop?.role)
    }

    private var machineState: JourneyStateMachine.State {
        JourneyStateMachine.State(status: status, currentStopIndex: currentStopIndex)
    }

    // MARK: Transitions

    /// Returns the journey after `event`, or throws if the transition isn't allowed.
    func applying(_ event: JourneyEvent, at date: Date = .now, source: TrackingMode? = nil) throws(JourneyTransitionError) -> JourneyProgress {
        let next = try JourneyStateMachine.transition(machineState, on: event, stopCount: route.stops.count)
        var copy = self
        copy.status = next.status
        copy.currentStopIndex = next.currentStopIndex
        switch event {
        case .arrived(let stopIndex):
            copy.arrivals.append(Arrival(stopIndex: stopIndex, confirmedAt: date, source: source ?? trackingMode))
        case .undo:
            if !copy.arrivals.isEmpty { copy.arrivals.removeLast() }
        case .start, .cancel:
            break
        }
        return copy
    }

    /// Confirms the rider is at `stopIndex`. Starting the journey is implied by
    /// the first confirmation. Returns `false` (unchanged) for duplicates or
    /// backwards moves instead of throwing, since those are expected from
    /// double taps and stale location samples.
    @discardableResult
    mutating func confirmArrival(atStopIndex stopIndex: Int, at date: Date = .now, source: TrackingMode? = nil) -> Bool {
        guard !isOver, stopIndex > currentStopIndex else { return false }
        if status == .readyToStart, let started = try? applying(.start) { self = started }
        guard let moved = try? applying(.arrived(stopIndex: stopIndex), at: date, source: source) else { return false }
        self = moved
        return true
    }

    /// Confirms arrival at the next stop.
    @discardableResult
    mutating func confirmArrivalAtNextStop(at date: Date = .now, source: TrackingMode? = nil) -> Bool {
        confirmArrival(atStopIndex: currentStopIndex + 1, at: date, source: source)
    }

    /// Takes back the last confirmation. Returns `false` if there's nothing to undo.
    @discardableResult
    mutating func undoLastArrival() -> Bool {
        guard let undone = try? applying(.undo) else { return false }
        self = undone
        return true
    }

    mutating func cancel() throws(JourneyTransitionError) {
        self = try applying(.cancel)
    }

    mutating func setTrackingMode(_ mode: TrackingMode) {
        trackingMode = mode
    }
}
