//
//  MetroCompanionApp.swift
//  MetroCompanion
//

import SwiftUI

@main
struct MetroCompanionApp: App {
    @State private var journeyController: JourneyController
    @State private var planner: PlannerModel
    @State private var router = AppRouter()

    init() {
        let planner = PlannerModel(provider: GTFSNetworkProvider())
        let controller = JourneyController(
            store: UserDefaultsJourneyStore(),
            liveActivities: Self.makeLiveActivityController(),
            location: Self.makeLocationService(),
            notifications: LocalJourneyNotificationService(),
            preferences: UserDefaultsJourneyPreferences(),
            coordinates: { [weak planner] in planner?.stationCoordinates ?? [:] },
            timingProvider: { [weak planner] route, fromStopIndex, departure, choice in
                planner?.timingPlan(for: route, fromStopIndex: fromStopIndex, departure: departure, choice: choice)
            }
        )
        _planner = State(initialValue: planner)
        _journeyController = State(initialValue: controller)
        // Registered in init (not in a view) so Live Activity buttons work even
        // when iOS launches the app in the background without showing UI.
        JourneyIntentBridge.confirmArrivalHandler = { journeyID, stopIndex in
            await controller.confirmArrivalFromLiveActivity(journeyID: journeyID, stopIndex: stopIndex)
        }
    }

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environment(journeyController)
                .environment(planner)
                .environment(router)
                .task {
                    await journeyController.restore()
                    await planner.loadIfNeeded()
                    #if DEBUG
                    await DebugLaunchOptions.apply(planner: planner, journeys: journeyController, router: router)
                    #endif
                }
        }
    }

    private static func makeLocationService() -> any LocationTrackingService {
        #if os(iOS)
        CoreLocationTrackingService()
        #else
        UnavailableLocationTrackingService()
        #endif
    }

    private static func makeLiveActivityController() -> any LiveActivityController {
        #if os(iOS)
        ActivityKitLiveActivityController()
        #else
        UnsupportedLiveActivityController()
        #endif
    }
}
