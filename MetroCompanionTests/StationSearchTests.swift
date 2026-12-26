//
//  StationSearchTests.swift
//  MetroCompanionTests
//

import Foundation
import Testing
@testable import MetroCompanion

@MainActor
struct StationSearchTests {
    let index = GTFSFixture.data.searchIndex

    @Test func blankQueryReturnsAllStationsAlphabetically() {
        let all = index.search("  ")
        #expect(all.count == 262)
        #expect(all.map(\.name) == all.map(\.name).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending })
    }

    @Test func prefixAndCaseInsensitiveMatching() {
        #expect(index.search("rajiv").first?.name == "Rajiv Chowk")
        #expect(index.search("KASHMERE").first?.name == "Kashmere Gate")
        #expect(index.search("chowk").contains { $0.name == "Rajiv Chowk" })
    }

    @Test func punctuationAndSectorAbbreviations() {
        // stops.txt mixes "Noida Sec-52" and "Noida Sector 51".
        #expect(index.search("sector 52").first?.name == "Noida Sec-52")
        #expect(index.search("sec 51").first?.name == "Noida Sector 51")
        #expect(index.search("dilli haat").first?.name == "Dilli Haat - INA")
        #expect(index.search("dwarka sector 21").first?.name == "Dwarka Sector - 21")
    }

    @Test func multiWordQueryRequiresEveryWord() {
        let results = index.search("noida 142")
        #expect(results.map(\.name) == ["Noida Sector 142"])
    }

    @Test func exactMatchRanksFirst() {
        #expect(index.search("Dwarka").first?.name == "Dwarka")
    }

    @Test func noMatchesReturnsEmpty() {
        #expect(index.search("zzzz").isEmpty)
    }
}
