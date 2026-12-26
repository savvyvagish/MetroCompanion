//
//  StationSearchIndex.swift
//  MetroCompanion
//

import Foundation

/// Offline station search over station names.
///
/// Matching ignores case, diacritics and punctuation, treats "sec"/"sector"
/// as equivalent, and requires every query word to prefix-match a word in the
/// name. Results rank exact matches, then name prefixes, then word prefixes.
nonisolated struct StationSearchIndex: Sendable {
    private struct Entry: Sendable {
        let station: Station
        let normalized: String
        let tokens: [String]
    }

    private let entries: [Entry]

    init(stations: [Station]) {
        entries = stations.map { station in
            let tokens = Self.tokens(station.name)
            return Entry(station: station, normalized: tokens.joined(separator: " "), tokens: tokens)
        }
    }

    /// All stations alphabetically when `query` is blank.
    func search(_ query: String, limit: Int? = nil) -> [Station] {
        let queryTokens = Self.tokens(query)
        guard !queryTokens.isEmpty else {
            return entries.map(\.station).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
        let joinedQuery = queryTokens.joined(separator: " ")
        var scored: [(score: Int, station: Station)] = []
        for entry in entries {
            guard queryTokens.allSatisfy({ q in entry.tokens.contains { $0.hasPrefix(q) } }) else { continue }
            let score: Int
            if entry.normalized == joinedQuery { score = 0 }
            else if entry.normalized.hasPrefix(joinedQuery) { score = 1 }
            else if entry.tokens.first?.hasPrefix(queryTokens[0]) == true { score = 2 }
            else { score = 3 }
            scored.append((score, entry.station))
        }
        scored.sort { lhs, rhs in
            lhs.score != rhs.score ? lhs.score < rhs.score
                : lhs.station.name.localizedCaseInsensitiveCompare(rhs.station.name) == .orderedAscending
        }
        let results = scored.map(\.station)
        return limit.map { Array(results.prefix($0)) } ?? results
    }

    /// Lowercased, diacritic-free words; "sec" is expanded to "sector" and
    /// letter/digit runs are split ("sec-52" → ["sector", "52"]).
    static func tokens(_ text: String) -> [String] {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en"))
        var words: [String] = []
        var current = ""
        var currentIsDigit = false
        for character in folded {
            guard character.isLetter || character.isNumber else {
                if !current.isEmpty { words.append(current); current = "" }
                continue
            }
            if !current.isEmpty && character.isNumber != currentIsDigit {
                words.append(current)
                current = ""
            }
            current.append(character)
            currentIsDigit = character.isNumber
        }
        if !current.isEmpty { words.append(current) }
        return words.map { $0 == "sec" ? "sector" : $0 }
    }
}
