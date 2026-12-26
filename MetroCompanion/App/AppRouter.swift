//
//  AppRouter.swift
//  MetroCompanion
//

import Observation

enum AppDestination: Hashable {
    case routeDetail(Route)
    case activeJourney
}

@Observable
final class AppRouter {
    var path: [AppDestination] = []

    func showActiveJourney() {
        // Replace any route detail on top so Back returns to Home.
        path = [.activeJourney]
    }
}
