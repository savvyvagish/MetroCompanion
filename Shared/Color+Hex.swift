//
//  Color+Hex.swift
//  Shared between MetroCompanion and MetroCompanionWidgetExtension.
//

import SwiftUI

extension Color {
    /// Creates a colour from a `#RRGGBB` or `RRGGBB` string. Falls back to gray for malformed input.
    nonisolated init(hex: String) {
        guard let (r, g, b) = Self.components(hex: hex) else {
            self = .gray
            return
        }
        self.init(red: r, green: g, blue: b)
    }

    /// A line colour adjusted to stay visible on the always-black Dynamic Island:
    /// dark colours (e.g. Blue, Magenta) are blended toward white just enough to read.
    nonisolated static func onDarkBackground(hex: String) -> Color {
        guard let (r, g, b) = components(hex: hex) else { return .gray }
        let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
        let lift = max(0, min(0.45, (0.45 - luminance) * 1.2))
        return Color(red: r + (1 - r) * lift, green: g + (1 - g) * lift, blue: b + (1 - b) * lift)
    }

    private nonisolated static func components(hex: String) -> (Double, Double, Double)? {
        let trimmed = hex.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard trimmed.count == 6, let value = UInt32(trimmed, radix: 16) else { return nil }
        return (Double((value >> 16) & 0xFF) / 255, Double((value >> 8) & 0xFF) / 255, Double(value & 0xFF) / 255)
    }
}
