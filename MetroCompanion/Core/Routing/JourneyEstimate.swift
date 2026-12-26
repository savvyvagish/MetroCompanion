//
//  JourneyEstimate.swift
//  MetroCompanion
//

import Foundation

/// A rough duration estimate from fixed per-stop and per-interchange
/// assumptions. It is not derived from timetables or live data and must be
/// labelled as an estimate wherever it is shown.
nonisolated struct JourneyEstimate: Sendable {
    var minutesPerStop = 2
    var minutesPerInterchange = 5

    func minutes(for route: Route) -> Int {
        route.numberOfStops * minutesPerStop + route.numberOfChanges * minutesPerInterchange
    }

    var assumptionDescription: String {
        "Assumes \(minutesPerStop) min per stop and \(minutesPerInterchange) min per interchange. Not a timetable."
    }
}
