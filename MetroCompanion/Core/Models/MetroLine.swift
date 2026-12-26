//
//  MetroLine.swift
//  MetroCompanion
//

import Foundation

/// Display identity of a metro line. Station order lives in `LineSequence`
/// so branched lines can be described by several sequences.
nonisolated struct MetroLine: Identifiable, Hashable, Codable, Sendable {
    typealias ID = String

    let id: ID
    /// e.g. "Yellow Line"
    let name: String
    /// e.g. "Yellow"
    let shortName: String
    /// `#RRGGBB`
    let colorHex: String

    /// Pseudo-line used for walking between stations inside a `Route`.
    static let walking = MetroLine(id: "walk", name: "Walk", shortName: "Walk", colorHex: "#8E8E93")

    var isWalking: Bool { id == Self.walking.id }
}

/// An ordered run of stations along one line (or one branch of a line).
nonisolated struct LineSequence: Hashable, Codable, Sendable {
    let lineID: MetroLine.ID
    let stationIDs: [Station.ID]
}

/// A walk between two distinct stations. Usable in both directions.
nonisolated struct StationTransfer: Hashable, Codable, Sendable {
    let from: Station.ID
    let to: Station.ID
    let distanceMeters: Int
    let walkingSeconds: Int
    /// True when derived from coordinates rather than stated by the data source.
    let isInferred: Bool

    var reversed: StationTransfer {
        StationTransfer(from: to, to: from, distanceMeters: distanceMeters, walkingSeconds: walkingSeconds, isInferred: isInferred)
    }
}
