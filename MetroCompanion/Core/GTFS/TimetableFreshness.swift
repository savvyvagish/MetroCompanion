//
//  TimetableFreshness.swift
//  MetroCompanion
//

import Foundation

/// How current the bundled static timetable is, using only what the feed states.
///
/// GTFS has no publication-date field. `feed_info.txt` (when present) gives a
/// version and validity window; otherwise the only signal is the date range in
/// `calendar.txt`. Nothing here says anything about live service.
nonisolated struct TimetableFreshness: Hashable, Sendable {
    enum Status: Hashable, Sendable {
        case current
        case expired
        case notYetValid
        /// The feed has no dates at all.
        case unknown
    }

    enum ValiditySource: String, Hashable, Sendable {
        case feedInfo = "feed_info.txt"
        case calendar = "calendar.txt"
    }

    let publisher: String?
    /// `feed_version` from feed_info.txt; `nil` when the feed doesn't state one.
    let version: String?
    let validFrom: GTFSDate?
    let validUntil: GTFSDate?
    let validitySource: ValiditySource?
    let status: Status

    init(feed: GTFSFeed, today: GTFSDate) {
        publisher = feed.feedInfo?.publisherName ?? feed.agencies.first?.name
        version = feed.feedInfo?.version
        if let info = feed.feedInfo, info.startDate != nil || info.endDate != nil {
            validFrom = info.startDate
            validUntil = info.endDate
            validitySource = .feedInfo
        } else if let start = feed.calendars.map(\.startDate).min(), let end = feed.calendars.map(\.endDate).max() {
            validFrom = start
            validUntil = end
            validitySource = .calendar
        } else {
            validFrom = nil
            validUntil = nil
            validitySource = nil
        }

        if let validUntil, today > validUntil {
            status = .expired
        } else if let validFrom, today < validFrom {
            status = .notYetValid
        } else if validFrom == nil && validUntil == nil {
            status = .unknown
        } else {
            status = .current
        }
    }

    /// e.g. "Valid until 31 Dec 2025 · expired"
    var summary: String {
        switch status {
        case .expired: "Valid until \(validUntil!.displayText) · expired"
        case .notYetValid: "Valid from \(validFrom!.displayText) · not yet in effect"
        case .current: validUntil.map { "Valid until \($0.displayText)" } ?? "Valid from \(validFrom!.displayText)"
        case .unknown: "Validity dates not stated"
        }
    }

    /// The feed's own version, or an explicit note that it isn't stated.
    var versionText: String { version ?? "Not stated in the data" }

    var validityText: String? {
        switch (validFrom, validUntil) {
        case let (from?, until?): "\(from.displayText) – \(until.displayText)"
        case let (from?, nil): "From \(from.displayText)"
        case let (nil, until?): "Until \(until.displayText)"
        case (nil, nil): nil
        }
    }
}

extension GTFSDate {
    /// e.g. "31 Dec 2025", independent of the device time zone.
    nonisolated var displayText: String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let date = calendar.date(from: DateComponents(year: year, month: month, day: day))!
        var style = Date.FormatStyle(date: .abbreviated, time: .omitted, locale: Locale(identifier: "en_GB"), calendar: calendar, timeZone: calendar.timeZone)
        style = style.day().month(.abbreviated).year()
        return date.formatted(style)
    }
}
