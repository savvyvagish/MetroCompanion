//
//  PlannerModel.swift
//  MetroCompanion
//

import Foundation
import Observation

/// A route duration and how it was derived, for labelling.
struct RouteDuration: Equatable {
    let seconds: Int
    var minutes: Int { Int((Double(seconds) / 60).rounded()) }
    /// "~31m"
    var text: String { ApproximateDuration.format(seconds: seconds) }
    /// e.g. "Typical scheduled time · static timetable"
    let caption: String
}

/// Loads transit data and turns an origin/destination selection into a route.
@Observable
final class PlannerModel {
    enum LoadState {
        case loading
        case loaded(TransitData)
        case failed(String)
    }

    private(set) var loadState: LoadState = .loading
    private(set) var routeResult: Result<Route, RoutePlanningError>?

    var originID: Station.ID? { didSet { recomputeRoute() } }
    var destinationID: Station.ID? { didSet { recomputeRoute() } }
    /// When the rider wants to leave. `nil` means "now", resolved at the moment of use.
    var departureTime: Date?
    var timetableChoice: TimetableChoice = .automatic

    /// Assumed time to change trains, used for typical durations and scheduled journeys.
    let transferSeconds = 180
    let demoEstimate = JourneyEstimate()

    @ObservationIgnored private let provider: any MetroNetworkProvider
    @ObservationIgnored private let planner: any RoutePlanner

    init(provider: any MetroNetworkProvider, planner: any RoutePlanner = GraphRoutePlanner()) {
        self.provider = provider
        self.planner = planner
    }

    var data: TransitData? {
        if case .loaded(let data) = loadState { return data }
        return nil
    }

    var network: MetroNetwork? { data?.network }
    /// Station coordinates for approximate arrival detection (empty for demo data).
    var stationCoordinates: [Station.ID: (latitude: Double, longitude: Double)] { data?.coordinates ?? [:] }
    var timetable: Timetable? { data?.timetable }
    var isDemoData: Bool { network?.source.isDemo ?? true }

    var origin: Station? { originID.flatMap { network?.station($0) } }
    var destination: Station? { destinationID.flatMap { network?.station($0) } }

    func loadIfNeeded() async {
        if data == nil { await load() }
    }

    func load() async {
        loadState = .loading
        do {
            loadState = .loaded(try await provider.loadTransitData())
        } catch {
            loadState = .failed("Station data couldn't be loaded. \(error.localizedDescription)")
        }
        // Drop selections that don't exist in the loaded data.
        if let originID, network?.station(originID) == nil { self.originID = nil }
        if let destinationID, network?.station(destinationID) == nil { self.destinationID = nil }
        recomputeRoute()
    }

    func swapStations() {
        let previousOrigin = originID
        originID = destinationID
        destinationID = previousOrigin
    }

    func line(_ id: MetroLine.ID) -> MetroLine? { network?.line(id) }

    var timingEngine: JourneyTimingEngine {
        JourneyTimingEngine(timetable: timetable, minimumTransferSeconds: transferSeconds)
    }

    /// The timing plan for `route` with the current departure time and timetable choice
    /// (or explicit overrides). Nil until data has loaded.
    func timingPlan(for route: Route, fromStopIndex: Int = 0, departure: Date? = nil, choice: TimetableChoice? = nil, now: Date = .now) -> JourneyTimingPlan? {
        guard data != nil else { return nil }
        return timingEngine.plan(route: route, fromStopIndex: fromStopIndex, departure: departure ?? departureTime ?? now,
                                 choice: choice ?? timetableChoice, now: now)
    }

    func searchStations(_ query: String) -> [Station] {
        data?.searchIndex.search(query) ?? []
    }

    func duration(for route: Route) -> RouteDuration? {
        if let timetable {
            guard let seconds = timetable.typicalDurationSeconds(for: route, transferSeconds: transferSeconds) else { return nil }
            return RouteDuration(seconds: seconds, caption: "Typical scheduled time · static timetable")
        }
        return RouteDuration(seconds: demoEstimate.minutes(for: route) * 60, caption: "Rough estimate · demo")
    }

    /// Explains where the route and its duration come from.
    var routeSourceNote: String {
        if isDemoData {
            return "Route from the demo planner and sample data. \(demoEstimate.assumptionDescription)"
        }
        return "Route from offline DMRC GTFS data. Durations are median scheduled run times plus \(transferSeconds / 60) min per change, not live predictions."
    }

    private func recomputeRoute() {
        guard let network, let originID, let destinationID else {
            routeResult = nil
            return
        }
        do {
            routeResult = .success(try planner.route(from: originID, to: destinationID, in: network))
        } catch {
            routeResult = .failure(error)
        }
    }
}
