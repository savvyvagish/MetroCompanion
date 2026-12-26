//
//  MetroNetworkProvider.swift
//  MetroCompanion
//

import Foundation

/// Everything the app needs from a data source. `timetable` and
/// `diagnostics` exist only for GTFS-backed data.
nonisolated struct TransitData: Sendable {
    let network: MetroNetwork
    let searchIndex: StationSearchIndex
    let timetable: Timetable?
    let diagnostics: GTFSDiagnostics?
    let freshness: TimetableFreshness?
    /// Station coordinates from the source data, when it has them.
    let coordinates: [Station.ID: (latitude: Double, longitude: Double)]

    init(
        network: MetroNetwork,
        timetable: Timetable? = nil,
        diagnostics: GTFSDiagnostics? = nil,
        freshness: TimetableFreshness? = nil,
        coordinates: [Station.ID: (latitude: Double, longitude: Double)] = [:]
    ) {
        self.network = network
        self.searchIndex = StationSearchIndex(stations: network.stations)
        self.timetable = timetable
        self.diagnostics = diagnostics
        self.freshness = freshness
        self.coordinates = coordinates
    }
}

/// Supplies station and timetable data. Swap implementations to change the
/// data source without touching UI or routing code.
nonisolated protocol MetroNetworkProvider: Sendable {
    func loadTransitData() async throws -> TransitData
}

/// Serves the hand-entered demo dataset (previews and tests).
nonisolated struct DemoNetworkProvider: MetroNetworkProvider {
    /// Optional artificial latency, useful for exercising loading states in previews.
    var simulatedLatency: Duration = .zero

    func loadTransitData() async throws -> TransitData {
        if simulatedLatency > .zero {
            try await Task.sleep(for: simulatedLatency)
        }
        let network = DemoNetworkData.network
        try network.validate()
        return TransitData(network: network)
    }
}

/// Loads a `MetroNetwork` encoded as JSON.
nonisolated struct JSONNetworkProvider: MetroNetworkProvider {
    let url: URL

    func loadTransitData() async throws -> TransitData {
        let data = try Data(contentsOf: url)
        let network = try JSONDecoder().decode(MetroNetwork.self, from: data)
        try network.validate()
        return TransitData(network: network)
    }
}

/// Loads the GTFS feed bundled in the app (Resources/GTFS → MetroCompanion.app/GTFS).
nonisolated struct GTFSNetworkProvider: MetroNetworkProvider {
    let directory: URL?
    var builder = GTFSNetworkBuilder()
    var now: @Sendable () -> Date = { Date() }

    init(directory: URL? = Bundle.main.url(forResource: "GTFS", withExtension: nil)) {
        self.directory = directory
    }

    func loadTransitData() async throws -> TransitData {
        guard let directory else { throw GTFSLoadError.directoryNotFound("app bundle (GTFS folder missing from target)") }
        let builder = builder, now = now
        // Parsing ~6 MB of stop times is CPU-bound; keep it off the main actor.
        return try await Task.detached(priority: .userInitiated) {
            try Self.load(directory: directory, builder: builder, today: now())
        }.value
    }

    static func load(directory: URL, builder: GTFSNetworkBuilder = GTFSNetworkBuilder(), today: Date) throws -> TransitData {
        let feed = try GTFSFeedLoader.load(from: directory)
        let built = builder.build(from: feed)
        try built.network.validate()
        let timetable = Timetable(feed: feed, built: built)
        let localToday = GTFSDate(today, timeZone: feed.timeZone)
        let diagnostics = GTFSValidator.diagnostics(feed: feed, built: built, timetable: timetable, today: localToday)
        return TransitData(network: built.network, timetable: timetable, diagnostics: diagnostics,
                           freshness: TimetableFreshness(feed: feed, today: localToday), coordinates: built.coordinates)
    }
}
