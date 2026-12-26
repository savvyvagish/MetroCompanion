//
//  DebugLaunchOptions.swift
//  MetroCompanion
//

#if DEBUG
import Foundation

/// Debug-only launch arguments for UI review and screenshots, e.g.
/// `-MCOrigin 21 -MCDestination 36 -MCScreen active -MCAdvance 3`.
/// Uses GTFS stop IDs. Not compiled into release builds.
enum DebugLaunchOptions {
    static func apply(planner: PlannerModel, journeys: JourneyController, router: AppRouter) async {
        let defaults = UserDefaults.standard
        guard let origin = defaults.string(forKey: "MCOrigin"),
              let destination = defaults.string(forKey: "MCDestination") else { return }
        planner.originID = origin
        planner.destinationID = destination
        guard case .success(let route)? = planner.routeResult else { return }

        switch defaults.string(forKey: "MCScreen") {
        case "detail":
            router.path = [.routeDetail(route)]
        case "active":
            await journeys.cancel()
            await journeys.finish()
            await journeys.start(route: route, isDemo: planner.isDemoData)
            for _ in 0..<defaults.integer(forKey: "MCAdvance") { await journeys.confirmArrivalAtNextStop() }
            router.showActiveJourney()
        default:
            break
        }
    }
}
#endif
