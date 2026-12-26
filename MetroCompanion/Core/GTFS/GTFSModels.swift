//
//  GTFSModels.swift
//  MetroCompanion
//
//  Typed rows for the GTFS files in Resources/GTFS. Optional properties map
//  to columns that are optional in GTFS or empty in the DMRC feed.
//

import Foundation

/// Seconds since the start of the service day. GTFS allows values past
/// 24:00:00 for trips that run after midnight.
nonisolated struct GTFSTime: Hashable, Comparable, Sendable, CustomStringConvertible {
    let secondsSinceMidnight: Int

    init(seconds: Int) { secondsSinceMidnight = seconds }

    /// Parses `H:MM:SS` or `HH:MM:SS`.
    init?(_ text: String) {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3,
              let h = Int(parts[0]), let m = Int(parts[1]), let s = Int(parts[2]),
              h >= 0, (0..<60).contains(m), (0..<60).contains(s) else { return nil }
        secondsSinceMidnight = h * 3600 + m * 60 + s
    }

    static func < (lhs: GTFSTime, rhs: GTFSTime) -> Bool { lhs.secondsSinceMidnight < rhs.secondsSinceMidnight }

    /// `HH:MM`, wrapping past midnight (e.g. 25:10 → 01:10).
    var clockText: String {
        let minutes = secondsSinceMidnight / 60
        return String(format: "%02d:%02d", (minutes / 60) % 24, minutes % 60)
    }

    var description: String {
        String(format: "%02d:%02d:%02d", secondsSinceMidnight / 3600, (secondsSinceMidnight / 60) % 60, secondsSinceMidnight % 60)
    }
}

/// A calendar date as written in GTFS (`YYYYMMDD`), independent of time zone.
nonisolated struct GTFSDate: Hashable, Comparable, Sendable, CustomStringConvertible {
    let year: Int
    let month: Int
    let day: Int

    init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    init?(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed.count == 8, let value = Int(trimmed) else { return nil }
        let year = value / 10000, month = (value / 100) % 100, day = value % 100
        guard (1...12).contains(month), (1...31).contains(day) else { return nil }
        self.init(year: year, month: month, day: day)
    }

    /// The local date of `date` in `timeZone` (the agency's zone, e.g. Asia/Kolkata).
    init(_ date: Date, timeZone: TimeZone) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        self.init(year: parts.year!, month: parts.month!, day: parts.day!)
    }

    private var ordinal: Int { year * 10000 + month * 100 + day }
    static func < (lhs: GTFSDate, rhs: GTFSDate) -> Bool { lhs.ordinal < rhs.ordinal }

    /// 1 = Monday … 7 = Sunday.
    var isoWeekday: Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let date = calendar.date(from: DateComponents(year: year, month: month, day: day))!
        let weekday = calendar.component(.weekday, from: date) // 1 = Sunday
        return weekday == 1 ? 7 : weekday - 1
    }

    func adding(days: Int) -> GTFSDate {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let date = calendar.date(from: DateComponents(year: year, month: month, day: day))!
        let shifted = calendar.date(byAdding: .day, value: days, to: date)!
        return GTFSDate(shifted, timeZone: calendar.timeZone)
    }

    var description: String { String(format: "%04d-%02d-%02d", year, month, day) }
}

nonisolated struct GTFSAgency: Hashable, Sendable {
    let id: String?
    let name: String
    let url: String
    let timezone: String
}

nonisolated struct GTFSStop: Hashable, Sendable {
    let id: String
    let code: String?
    let name: String
    let latitude: Double
    let longitude: Double
    /// 0/empty = stop or platform, 1 = station, 2+ = entrances/nodes. Absent in the DMRC feed.
    let locationType: Int
    /// Parent station for platforms. Absent in the DMRC feed.
    let parentStation: String?
}

nonisolated struct GTFSRoute: Hashable, Sendable {
    let id: String
    let agencyID: String?
    let shortName: String
    let longName: String
    let type: Int
    /// `RRGGBB`, if provided. Empty in the DMRC feed.
    let color: String?
}

nonisolated struct GTFSTrip: Hashable, Sendable {
    let id: String
    let routeID: String
    let serviceID: String
    let headsign: String?
    let directionID: Int?
    let shapeID: String?
}

nonisolated struct GTFSCalendar: Hashable, Sendable {
    let serviceID: String
    /// Indexed by ISO weekday - 1 (Monday = 0).
    let weekdays: [Bool]
    let startDate: GTFSDate
    let endDate: GTFSDate

    func runs(onWeekday isoWeekday: Int) -> Bool { weekdays[isoWeekday - 1] }

    func isActive(on date: GTFSDate) -> Bool {
        date >= startDate && date <= endDate && runs(onWeekday: date.isoWeekday)
    }
}

nonisolated struct GTFSStopTime: Hashable, Sendable {
    let tripID: String
    let arrival: GTFSTime
    let departure: GTFSTime
    let stopID: String
    let sequence: Int
    /// 1 = no pickup. All 0 in the DMRC feed.
    let pickupType: Int
    /// 1 = no drop-off. All 0 in the DMRC feed.
    let dropOffType: Int
}

/// feed_info.txt: who published the feed and for which period. Absent from the DMRC feed.
nonisolated struct GTFSFeedInfo: Hashable, Sendable {
    let publisherName: String
    let version: String?
    let startDate: GTFSDate?
    let endDate: GTFSDate?
}

nonisolated struct GTFSShapePoint: Hashable, Sendable {
    let shapeID: String
    let latitude: Double
    let longitude: Double
    let sequence: Int
    let distanceTraveled: Double?
}
