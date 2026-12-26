//
//  ApproximateDuration.swift
//  Shared between MetroCompanion and MetroCompanionWidgetExtension.
//

import Foundation

/// The one way journey durations are written: approximate, whole minutes, no seconds.
/// `~50m`, `~1h 5m`, `<1m`. Used by every screen and Live Activity presentation.
nonisolated enum ApproximateDuration {
    static func format(seconds: Int) -> String {
        let minutes = Int((Double(max(seconds, 0)) / 60).rounded())
        if minutes < 1 { return "<1m" }
        if minutes < 60 { return "~\(minutes)m" }
        let hours = minutes / 60, rest = minutes % 60
        return rest == 0 ? "~\(hours)h" : "~\(hours)h \(rest)m"
    }

    static func format(_ interval: TimeInterval) -> String { format(seconds: Int(interval.rounded())) }

    /// Spoken form for VoiceOver: "about 50 minutes".
    static func spoken(seconds: Int) -> String {
        let minutes = Int((Double(max(seconds, 0)) / 60).rounded())
        if minutes < 1 { return "less than a minute" }
        if minutes < 60 { return "about \(minutes) minute\(minutes == 1 ? "" : "s")" }
        let hours = minutes / 60, rest = minutes % 60
        let h = "\(hours) hour\(hours == 1 ? "" : "s")"
        return rest == 0 ? "about \(h)" : "about \(h) \(rest) minute\(rest == 1 ? "" : "s")"
    }
}
