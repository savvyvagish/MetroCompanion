//
//  CSVParserTests.swift
//  MetroCompanionTests
//

import Foundation
import Testing
@testable import MetroCompanion

@MainActor
struct CSVParserTests {
    private func parse(_ text: String) -> CSVTable { CSVParser.parse(Data(text.utf8)) }

    @Test func parsesSimpleRows() {
        let table = parse("a,b,c\n1,2,3\n4,5,6\n")
        #expect(table.header == ["a", "b", "c"])
        #expect(table.rows.map(\.fields) == [["1", "2", "3"], ["4", "5", "6"]])
        #expect(table.issues.isEmpty)
    }

    @Test func handlesQuotedCommasEscapedQuotesAndNewlines() {
        let table = parse("id,name,note\n1,\"Sector 55-56, Gurugram\",\"He said \"\"hi\"\"\"\n2,\"Line one\nLine two\",x\n")
        #expect(table.rows.count == 2)
        #expect(table.rows[0].fields == ["1", "Sector 55-56, Gurugram", "He said \"hi\""])
        #expect(table.rows[1].fields == ["2", "Line one\nLine two", "x"])
        #expect(table.issues.isEmpty)
    }

    @Test func handlesCRLFAndLoneCRLineEndings() {
        #expect(parse("a,b\r\n1,2\r\n3,4\r\n").rows.map(\.fields) == [["1", "2"], ["3", "4"]])
        #expect(parse("a,b\r1,2\r3,4").rows.map(\.fields) == [["1", "2"], ["3", "4"]])
    }

    @Test func stripsBOMAndToleratesMissingFinalNewline() {
        let table = CSVParser.parse(Data([0xEF, 0xBB, 0xBF] + Array("stop_id,stop_name\n1,Rajiv Chowk".utf8)))
        #expect(table.header == ["stop_id", "stop_name"])
        #expect(table.rows.map(\.fields) == [["1", "Rajiv Chowk"]])
    }

    @Test func keepsEmptyFieldsAndSkipsBlankLines() {
        let table = parse("a,b,c\n\n1,,\n\n,2,\n")
        #expect(table.rows.map(\.fields) == [["1", "", ""], ["", "2", ""]])
    }

    @Test func skipsRowsWithWrongFieldCountAndReportsLine() {
        let table = parse("a,b\n1,2\n3\n4,5,6\n7,8\n")
        #expect(table.rows.map(\.fields) == [["1", "2"], ["7", "8"]])
        #expect(table.issues == [
            CSVIssue(line: 3, kind: .wrongFieldCount(expected: 2, found: 1)),
            CSVIssue(line: 4, kind: .wrongFieldCount(expected: 2, found: 3)),
        ])
    }

    @Test func reportsLineNumbersAfterMultilineFields() {
        let table = parse("a,b\n1,\"x\ny\"\n2\n")
        #expect(table.issues == [CSVIssue(line: 4, kind: .wrongFieldCount(expected: 2, found: 1))])
    }

    @Test func reportsUnterminatedQuote() {
        let table = parse("a,b\n1,\"never closed\n2,3\n")
        #expect(table.issues.contains(CSVIssue(line: 2, kind: .unterminatedQuote)))
    }

    @Test func keepsStrayQuoteLiterallyWithIssue() {
        let table = parse("a,b\n1,5\"6\n")
        #expect(table.rows.first?.fields == ["1", "5\"6"])
        #expect(table.issues == [CSVIssue(line: 2, kind: .unexpectedQuote)])
    }

    @Test func replacesInvalidUTF8AndReportsIt() {
        let table = CSVParser.parse(Data(Array("a,b\n1,".utf8) + [0xFF, 0xFE] + Array("\n".utf8)))
        #expect(table.rows.count == 1)
        #expect(table.rows[0].fields[1].contains("\u{FFFD}"))
        #expect(table.issues == [CSVIssue(line: 2, kind: .invalidUTF8)])
    }

    @Test func preservesNonASCIIText() {
        let table = parse("name\nदिल्ली मेट्रो\n")
        #expect(table.rows.first?.fields == ["दिल्ली मेट्रो"])
    }

    @Test func emptyInputHasNoHeader() {
        let table = parse("")
        #expect(table.header.isEmpty)
        #expect(table.issues.contains { $0.kind == .emptyHeader })
    }
}
