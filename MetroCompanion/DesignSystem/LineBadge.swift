//
//  LineBadge.swift
//  MetroCompanion
//

import SwiftUI

extension MetroLine {
    /// The line colour, lifted in Dark Mode so dark lines (Blue, Magenta) stay visible on dark surfaces.
    var color: Color {
        #if os(iOS) || os(visionOS)
        let light = UIColor(Color(hex: colorHex)), dark = UIColor(Color.onDarkBackground(hex: colorHex))
        return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? dark : light })
        #else
        return Color(hex: colorHex)
        #endif
    }
}

/// Small coloured dots for the lines serving a station.
struct LineDots: View {
    let lines: [MetroLine]

    var body: some View {
        HStack(spacing: 3) {
            ForEach(lines) { line in
                Circle().fill(line.color).frame(width: 8, height: 8)
            }
        }
        .accessibilityHidden(true)
    }
}
