//
//  DemoNetworkData.swift
//  MetroCompanion
//
//  DEMO DATA. A small, hand-entered subset of three Delhi Metro lines for
//  development and testing. It is not official DMRC data, has not been
//  verified, omits most stations and lines, and must not be presented as a
//  complete or authoritative network. Replace with imported official static
//  data via `JSONNetworkProvider`.
//

import Foundation

nonisolated enum DemoNetworkData {
    static let note = "Sample subset of three lines. Not official DMRC data."

    static let yellow = MetroLine(id: "yellow", name: "Yellow Line", shortName: "Yellow", colorHex: "#F2C200")
    static let blue = MetroLine(id: "blue", name: "Blue Line", shortName: "Blue", colorHex: "#1E63B5")
    static let violet = MetroLine(id: "violet", name: "Violet Line", shortName: "Violet", colorHex: "#7B3F98")

    /// Ordered station names per line (one direction).
    private static let yellowNames = [
        "Vishwavidyalaya", "Vidhan Sabha", "Civil Lines", "Kashmere Gate", "Chandni Chowk",
        "Chawri Bazar", "New Delhi", "Rajiv Chowk", "Patel Chowk", "Central Secretariat",
        "Udyog Bhawan", "Lok Kalyan Marg", "Jor Bagh", "Dilli Haat - INA", "AIIMS",
        "Green Park", "Hauz Khas",
    ]
    private static let blueNames = [
        "Kirti Nagar", "Shadipur", "Patel Nagar", "Rajendra Place", "Karol Bagh",
        "Jhandewalan", "R K Ashram Marg", "Rajiv Chowk", "Barakhamba Road", "Mandi House",
        "Supreme Court", "Indraprastha", "Yamuna Bank",
    ]
    private static let violetNames = [
        "Kashmere Gate", "Lal Quila", "Jama Masjid", "Delhi Gate", "ITO",
        "Mandi House", "Janpath", "Central Secretariat", "Khan Market", "JLN Stadium",
        "Jangpura", "Lajpat Nagar",
    ]

    static let network: MetroNetwork = {
        let named: [(MetroLine, [String])] = [(yellow, yellowNames), (blue, blueNames), (violet, violetNames)]

        var linesForStation: [Station.ID: [MetroLine.ID]] = [:]
        var nameForStation: [Station.ID: String] = [:]
        var order: [Station.ID] = []
        let sequences = named.map { line, names in
            LineSequence(lineID: line.id, stationIDs: names.map { name in
                let id = slug(name)
                if nameForStation[id] == nil {
                    nameForStation[id] = name
                    order.append(id)
                }
                linesForStation[id, default: []].append(line.id)
                return id
            })
        }
        let stations = order.map { Station(id: $0, name: nameForStation[$0]!, lineIDs: linesForStation[$0]!) }

        return MetroNetwork(
            source: .demo(note: note),
            lines: named.map(\.0),
            stations: stations,
            sequences: sequences
        )
    }()

    static func slug(_ name: String) -> String {
        name.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: "-")
    }
}
