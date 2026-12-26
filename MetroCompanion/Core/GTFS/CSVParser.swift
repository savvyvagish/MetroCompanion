//
//  CSVParser.swift
//  MetroCompanion
//

import Foundation

/// A problem found while reading a delimited file. Parsing continues past it.
nonisolated struct CSVIssue: Hashable, Sendable, CustomStringConvertible {
    enum Kind: Hashable, Sendable {
        case invalidUTF8
        case unterminatedQuote
        case unexpectedQuote
        case wrongFieldCount(expected: Int, found: Int)
        case emptyHeader
    }

    let line: Int
    let kind: Kind

    var description: String {
        switch kind {
        case .invalidUTF8: "line \(line): invalid UTF-8 (replaced with U+FFFD)"
        case .unterminatedQuote: "line \(line): quoted field is never closed"
        case .unexpectedQuote: "line \(line): stray quote inside an unquoted field (kept literally)"
        case .wrongFieldCount(let expected, let found): "line \(line): expected \(expected) fields, found \(found) (row skipped)"
        case .emptyHeader: "file has no header row"
        }
    }
}

/// A parsed CSV file: header plus rows whose width matches the header.
nonisolated struct CSVTable: Sendable {
    let header: [String]
    /// Each row paired with the 1-based physical line it started on.
    let rows: [(line: Int, fields: [String])]
    let issues: [CSVIssue]

    func columnIndex(_ name: String) -> Int? { header.firstIndex(of: name) }
}

/// RFC 4180-style parser over raw bytes.
///
/// Handles quoted fields, escaped quotes (`""`), delimiters and line breaks
/// inside quotes, LF / CRLF / lone CR line endings, a UTF-8 BOM, and blank
/// lines. Malformed input is reported as `CSVIssue`s instead of throwing, and
/// rows with the wrong number of fields are skipped.
nonisolated enum CSVParser {
    static func parse(_ data: Data, delimiter: UInt8 = UInt8(ascii: ",")) -> CSVTable {
        var records: [(line: Int, fields: [String])] = []
        var issues: [CSVIssue] = []

        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let bytes = raw.bindMemory(to: UInt8.self)
            var index = 0
            let end = bytes.count
            // Skip UTF-8 BOM.
            if end >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF { index = 3 }

            let quote = UInt8(ascii: "\""), cr = UInt8(ascii: "\r"), lf = UInt8(ascii: "\n")
            var line = 1
            var fields: [String] = []
            var field: [UInt8] = []
            field.reserveCapacity(64)
            var inQuotes = false
            var fieldWasQuoted = false
            var recordStartLine = 1
            var recordHasContent = false

            func finishField() {
                if let string = String(validating: field, as: UTF8.self) {
                    fields.append(string)
                } else {
                    issues.append(CSVIssue(line: line, kind: .invalidUTF8))
                    fields.append(String(decoding: field, as: UTF8.self))
                }
                field.removeAll(keepingCapacity: true)
                fieldWasQuoted = false
            }

            func finishRecord() {
                finishField()
                // A completely empty line yields one empty field; ignore it.
                if recordHasContent || fields.count > 1 {
                    records.append((recordStartLine, fields))
                }
                fields.removeAll(keepingCapacity: true)
                recordHasContent = false
            }

            while index < end {
                let byte = bytes[index]
                if inQuotes {
                    if byte == quote {
                        if index + 1 < end, bytes[index + 1] == quote {
                            field.append(quote)
                            index += 1
                        } else {
                            inQuotes = false
                        }
                    } else {
                        if byte == lf || (byte == cr && !(index + 1 < end && bytes[index + 1] == lf)) { line += 1 }
                        field.append(byte)
                    }
                } else {
                    switch byte {
                    case delimiter:
                        recordHasContent = true
                        finishField()
                    case quote:
                        recordHasContent = true
                        if field.isEmpty && !fieldWasQuoted {
                            inQuotes = true
                            fieldWasQuoted = true
                        } else {
                            issues.append(CSVIssue(line: line, kind: .unexpectedQuote))
                            field.append(byte)
                        }
                    case cr:
                        finishRecord()
                        if index + 1 < end, bytes[index + 1] == lf { index += 1 }
                        line += 1
                        recordStartLine = line
                    case lf:
                        finishRecord()
                        line += 1
                        recordStartLine = line
                    default:
                        recordHasContent = true
                        field.append(byte)
                    }
                }
                index += 1
            }

            if inQuotes {
                issues.append(CSVIssue(line: recordStartLine, kind: .unterminatedQuote))
            }
            if recordHasContent || !field.isEmpty || !fields.isEmpty {
                finishRecord()
            }
        }

        guard let first = records.first else {
            return CSVTable(header: [], rows: [], issues: issues + [CSVIssue(line: 1, kind: .emptyHeader)])
        }
        let header = first.fields.map { $0.trimmingCharacters(in: .whitespaces) }
        var rows: [(line: Int, fields: [String])] = []
        rows.reserveCapacity(records.count - 1)
        for record in records.dropFirst() {
            if record.fields.count == header.count {
                rows.append(record)
            } else {
                issues.append(CSVIssue(line: record.line, kind: .wrongFieldCount(expected: header.count, found: record.fields.count)))
            }
        }
        return CSVTable(header: header, rows: rows, issues: issues)
    }
}
