//
//  Station.swift
//  MetroCompanion
//

import Foundation

nonisolated struct Station: Identifiable, Hashable, Codable, Sendable {
    typealias ID = String

    let id: ID
    let name: String
    /// Lines serving this station within the loaded dataset.
    let lineIDs: [MetroLine.ID]

    var isInterchange: Bool { lineIDs.count > 1 }
}
