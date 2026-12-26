//
//  JourneyTimingSnapshot.swift
//  MetroCompanion
//

import Foundation

/// What a timing plan says right now, given what the rider has confirmed.
///
/// Durations come from the plan's segments, measured from its checkpoint (the
/// last confirmed station), never from the clock. The clock is used for one
/// thing only: noticing that a milestone's expected time has passed without a
/// confirmation, so the UI can say the estimate may be out of date.
nonisolated struct JourneyTimingSnapshot: Hashable, Sendable {
    nonisolated enum Reliability: Hashable, Sendable {
        /// Scheduled or pattern times, and nothing contradicts them yet.
        case onPlan
        /// Typical run times only: no specific trains, waiting not included.
        case approximate
        /// The next milestone's expected time has passed without a confirmation.
        case overdue(stopIndex: Int, since: Date)
        case unavailable
    }

    /// The next unconfirmed change, or the destination once no change remains.
    let next: JourneyMilestone?
    /// Changes after `next`.
    let laterChanges: [JourneyMilestone]
    let destination: JourneyMilestone?
    let reliability: Reliability
    /// Estimated time from the checkpoint to `next` / to the destination.
    let secondsToNext: Int?
    let secondsToDestination: Int?

    var needsRecalculation: Bool {
        if case .overdue = reliability { return true }
        return false
    }

    /// How late a milestone can be before the plan is questioned.
    static let tolerance: TimeInterval = 180

    static func evaluate(plan: JourneyTimingPlan, journey: JourneyProgress, now: Date) -> JourneyTimingSnapshot {
        // Milestones at or before the confirmed stop are done. (A plan from an older checkpoint
        // would still list them; this keeps the snapshot right even before a recalculation lands.)
        let remaining = plan.milestones.filter { $0.stopIndex > journey.currentStopIndex }
        let next = remaining.first
        let later = Array(remaining.dropFirst().filter(\.isChange))
        let destination = plan.milestones.last { $0.kind == .destination }

        guard plan.hasETA, !journey.isOver else {
            return JourneyTimingSnapshot(next: next, laterChanges: later, destination: destination,
                                         reliability: .unavailable, secondsToNext: nil, secondsToDestination: nil)
        }
        let toNext = next.map { plan.secondsFromCheckpoint(toStopIndex: $0.stopIndex) }
        let toDestination = destination.map { plan.secondsFromCheckpoint(toStopIndex: $0.stopIndex) }

        var reliability: Reliability = plan.basis == .typicalRunTimes ? .approximate : .onPlan
        if let next, let toNext {
            let expected = plan.checkpointTime.addingTimeInterval(TimeInterval(toNext))
            if now.timeIntervalSince(expected) > tolerance {
                reliability = .overdue(stopIndex: next.stopIndex, since: expected)
            }
        }
        return JourneyTimingSnapshot(next: next, laterChanges: later, destination: destination, reliability: reliability,
                                     secondsToNext: toNext, secondsToDestination: toDestination)
    }

    /// When the Live Activity should be marked stale: shortly after the next milestone's expected time.
    static func staleDate(plan: JourneyTimingPlan, journey: JourneyProgress) -> Date? {
        guard plan.hasETA, !journey.isOver,
              let next = plan.milestones.first(where: { $0.stopIndex > journey.currentStopIndex }) else { return nil }
        let toNext = plan.secondsFromCheckpoint(toStopIndex: next.stopIndex)
        return plan.checkpointTime.addingTimeInterval(TimeInterval(toNext) + tolerance)
    }
}
