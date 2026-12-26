//
//  MetroNetwork.swift
//  MetroCompanion
//

import Foundation

/// Where a network's static data came from.
nonisolated enum NetworkDataSource: Hashable, Codable, Sendable {
    /// Hand-entered sample data. Never presented as official.
    case demo(note: String)
    /// Imported from an official static dataset (e.g. DMRC GTFS).
    case official(publisher: String, version: String)

    var isDemo: Bool {
        if case .demo = self { return true }
        return false
    }
}

/// Static description of a metro network: stations, lines and station order.
///
/// This type is `Codable` so an importer for official data can produce it as
/// JSON and load it through `JSONNetworkProvider` without touching UI code.
nonisolated struct MetroNetwork: Hashable, Codable, Sendable {
    let source: NetworkDataSource
    let lines: [MetroLine]
    let stations: [Station]
    let sequences: [LineSequence]
    /// Walking connections between distinct stations (e.g. separate stations with a walkway).
    let transfers: [StationTransfer]

    private let stationsByID: [Station.ID: Station]
    private let linesByID: [MetroLine.ID: MetroLine]

    init(
        source: NetworkDataSource,
        lines: [MetroLine],
        stations: [Station],
        sequences: [LineSequence],
        transfers: [StationTransfer] = []
    ) {
        self.source = source
        self.lines = lines
        self.stations = stations
        self.sequences = sequences
        self.transfers = transfers
        self.stationsByID = Dictionary(stations.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.linesByID = Dictionary(lines.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    func station(_ id: Station.ID) -> Station? { stationsByID[id] }
    func line(_ id: MetroLine.ID) -> MetroLine? { linesByID[id] }

    /// Walking transfers touching `stationID`, oriented to start there.
    func transfers(from stationID: Station.ID) -> [StationTransfer] {
        transfers.compactMap { transfer in
            if transfer.from == stationID { return transfer }
            if transfer.to == stationID { return transfer.reversed }
            return nil
        }
    }

    /// Stations sorted alphabetically for pickers.
    var stationsSortedByName: [Station] {
        stations.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: Validation

    enum ValidationError: Error, Equatable {
        case duplicateStationID(Station.ID)
        case duplicateLineID(MetroLine.ID)
        case unknownLine(MetroLine.ID)
        case unknownStation(Station.ID, inLine: MetroLine.ID)
        case stationLineMismatch(Station.ID, MetroLine.ID)
        case unknownTransferStation(Station.ID)
    }

    /// Checks internal consistency so bad imports fail loudly instead of producing wrong routes.
    func validate() throws {
        if let dup = Self.firstDuplicate(stations.map(\.id)) { throw ValidationError.duplicateStationID(dup) }
        if let dup = Self.firstDuplicate(lines.map(\.id)) { throw ValidationError.duplicateLineID(dup) }
        for sequence in sequences {
            guard linesByID[sequence.lineID] != nil else { throw ValidationError.unknownLine(sequence.lineID) }
            for stationID in sequence.stationIDs {
                guard let station = stationsByID[stationID] else {
                    throw ValidationError.unknownStation(stationID, inLine: sequence.lineID)
                }
                guard station.lineIDs.contains(sequence.lineID) else {
                    throw ValidationError.stationLineMismatch(stationID, sequence.lineID)
                }
            }
        }
        for transfer in transfers {
            for id in [transfer.from, transfer.to] where stationsByID[id] == nil {
                throw ValidationError.unknownTransferStation(id)
            }
        }
    }

    private static func firstDuplicate(_ ids: [String]) -> String? {
        var seen = Set<String>()
        return ids.first { !seen.insert($0).inserted }
    }

    // MARK: Codable (lookup tables are derived, not encoded)

    private enum CodingKeys: String, CodingKey {
        case source, lines, stations, sequences, transfers
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            source: try container.decode(NetworkDataSource.self, forKey: .source),
            lines: try container.decode([MetroLine].self, forKey: .lines),
            stations: try container.decode([Station].self, forKey: .stations),
            sequences: try container.decode([LineSequence].self, forKey: .sequences),
            transfers: try container.decodeIfPresent([StationTransfer].self, forKey: .transfers) ?? []
        )
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(source, forKey: .source)
        try container.encode(lines, forKey: .lines)
        try container.encode(stations, forKey: .stations)
        try container.encode(sequences, forKey: .sequences)
        try container.encode(transfers, forKey: .transfers)
    }
}
