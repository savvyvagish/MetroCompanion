//
//  MetroJourneyAttributes.swift
//  Shared between MetroCompanion and MetroCompanionWidgetExtension.
//

import Foundation
#if os(iOS)
import ActivityKit
#endif

/// How the shown station was established, for a small indicator on the Live Activity.
/// Absent (`nil`) means progress is confirmed manually.
nonisolated enum LiveTrackingIndicator: String, Codable, Hashable, Sendable {
    /// Automatic tracking is on and has usable location fixes.
    case automatic
    /// Automatic tracking is on but there's no usable fix (often underground);
    /// the station shown is the last confirmed one.
    case signalLost
}

/// Remaining-journey estimate shown in the app and on the Live Activity.
///
/// Durations are measured from the last confirmed checkpoint and summed from
/// the remaining segments; they don't tick down with the clock. All are
/// static-timetable estimates (or labelled approximations), never live.
nonisolated struct JourneyETAContent: Codable, Hashable, Sendable {
    nonisolated struct Change: Codable, Hashable, Sendable {
        var stationName: String
        var stopIndex: Int
        /// "Blue Line"; for a train change on the same line, that line.
        var toLineName: String
        var toLineShortName: String
        var toLineColorHex: String
        var isWalk: Bool
        var isSameLine: Bool
        var walkToStationName: String?
        /// Estimated time from the checkpoint to reaching the change station.
        var secondsFromCheckpoint: Int
    }

    /// "Scheduled", "Timetable pattern" or "Approximate".
    var basisLabel: String
    var isApproximate: Bool
    /// True when waiting for the first train isn't included in the durations.
    var excludesWaiting: Bool
    /// The station the durations are measured from (origin or last confirmed).
    var checkpointName: String
    /// Estimated time from the checkpoint to the destination.
    var secondsToDestination: Int
    /// The next change, if one remains. When nil, the destination is the primary item.
    var nextChange: Change?
    /// How many more changes follow `nextChange`.
    var laterChanges: Int
    /// The next milestone's expected time has passed without a confirmation.
    var mayBeOutOfDate: Bool

    /// The stop the rider would confirm next from the Live Activity.
    var primaryStopIndex: Int? { nextChange?.stopIndex }
    var primarySeconds: Int { nextChange?.secondsFromCheckpoint ?? secondsToDestination }

    /// "~13m" to the next change (or destination); "~31m" to the destination.
    var primaryDurationText: String { ApproximateDuration.format(seconds: primarySeconds) }
    var destinationDurationText: String { ApproximateDuration.format(seconds: secondsToDestination) }

    /// "Change at Rajiv Chowk", "Walk to Noida Sector 51", "Change trains at Qutab Minar".
    var primaryTitle: String? {
        guard let change = nextChange else { return nil }
        if change.isWalk, let to = change.walkToStationName { return "Walk to \(to)" }
        return change.isSameLine ? "Change trains at \(change.stationName)" : "Change at \(change.stationName)"
    }
}

/// Live Activity payload for a metro journey.
///
/// Static fields describe the journey as a whole; `ContentState` carries the
/// progress that changes as the rider moves between stations. Everything is
/// plain display data so the widget extension never needs the app's models.
nonisolated struct MetroJourneyAttributes: Codable, Hashable, Sendable {
    nonisolated struct ContentState: Codable, Hashable, Sendable {
        var currentStationName: String
        /// `nil` once the rider has arrived at the destination.
        var nextStationName: String?
        var remainingStops: Int
        var lineName: String
        var lineShortName: String
        var lineColorHex: String
        /// 0...1 fraction of stops travelled.
        var progress: Double
        /// e.g. "Change at Rajiv Chowk for Blue Line"; `nil` when no change is ahead.
        var interchangeHint: String?
        var hasArrived: Bool
        /// True when `interchangeHint` applies to the current station ("Change here…").
        /// Optional so content encoded before this field existed still decodes.
        var changeAtCurrentStation: Bool? = nil
        /// Position along the route, so a confirmation from the Live Activity can
        /// name the stop it refers to and stale taps are ignored. Optional for compatibility.
        var currentStopIndex: Int? = nil
        /// True when the next stop is a line change. Optional for compatibility.
        var nextStopIsInterchange: Bool? = nil
        /// Automatic-tracking indicator; `nil` for manual progress. Optional for compatibility.
        var tracking: LiveTrackingIndicator? = nil
        /// Remaining-journey estimate; `nil` when no estimate is possible. Optional for
        /// compatibility (a new key, so content from older builds still decodes).
        var eta: JourneyETAContent? = nil

        /// True when the next stop is the destination.
        var nextStopIsDestination: Bool { !hasArrived && remainingStops == 1 }

        /// The most useful single line under the station name.
        var secondaryLine: String? {
            if hasArrived { return nil }
            if changeAtCurrentStation == true, let interchangeHint { return interchangeHint }
            guard let nextStationName else { return nil }
            if nextStopIsDestination { return "Next · \(nextStationName) · last stop" }
            if nextStopIsInterchange == true { return "Next · \(nextStationName) · change" }
            return "Next · \(nextStationName)"
        }

        /// The stop a "reached the next station" confirmation refers to, when known.
        var nextStopIndex: Int? { currentStopIndex.map { $0 + 1 } }

        /// An interchange coming up later, shown separately from the next station.
        var upcomingChangeHint: String? {
            changeAtCurrentStation == true ? nil : interchangeHint
        }

        var remainingStopsText: String { remainingStops == 1 ? "stop" : "stops" }
    }

    /// Matches `JourneyProgress.id` so the app can reattach after relaunch.
    var journeyID: String
    var originName: String
    var destinationName: String
    /// True when station data and progress are demo/simulated, not live transit data.
    var isDemo: Bool
}

#if os(iOS)
extension MetroJourneyAttributes: ActivityAttributes {}
#endif
