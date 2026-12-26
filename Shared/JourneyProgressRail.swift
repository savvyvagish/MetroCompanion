//
//  JourneyProgressRail.swift
//  Shared between MetroCompanion and MetroCompanionWidgetExtension.
//

import SwiftUI

/// A thin route track with a line-coloured fill, a ringed knob at the
/// current position and a small destination marker at the end.
///
/// Used by the in-app journey hero and the Live Activity so both read the same.
struct JourneyProgressRail: View {
    let progress: Double
    let color: Color
    var trackHeight: CGFloat = 4
    var knobSize: CGFloat = 12

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            let fraction = min(max(progress, 0), 1)
            let travel = max(proxy.size.width - knobSize, 0)
            let knobX = travel * fraction

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.quaternary)
                    .frame(height: trackHeight)

                // Destination marker.
                Circle()
                    .strokeBorder(.secondary, lineWidth: 1.5)
                    .frame(width: knobSize - 4, height: knobSize - 4)
                    .offset(x: proxy.size.width - knobSize + 2)

                Capsule()
                    .fill(color)
                    .frame(width: knobX + knobSize / 2, height: trackHeight)

                Circle()
                    .fill(.white)
                    .overlay(Circle().strokeBorder(color, lineWidth: 3))
                    .frame(width: knobSize, height: knobSize)
                    .offset(x: knobX)
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: knobSize)
        .animation(reduceMotion ? .linear(duration: 0.15) : .spring(duration: 0.6, bounce: 0), value: progress)
        .accessibilityElement()
        .accessibilityLabel("Journey progress")
        .accessibilityValue("\(Int((min(max(progress, 0), 1) * 100).rounded())) percent")
    }
}

/// Coloured dot plus line name: the one place line colour carries identity.
struct LineIndicator: View {
    let name: String
    let color: Color
    var font: Font = .caption.weight(.semibold)

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
            Text(name)
                .font(font)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Station name that slides in when it changes, without changing height.
struct StationNameText: View {
    let name: String
    let font: Font
    let reduceMotion: Bool

    var body: some View {
        Text(name)
            .font(font)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .id(name)
            .transition(.stationChange(reduceMotion: reduceMotion))
    }
}

/// Small marker for automatic tracking: "Auto", or "No GPS" when the shown
/// station is only the last confirmed one. `compact` drops the text.
struct TrackingIndicatorBadge: View {
    let indicator: LiveTrackingIndicator
    var compact = false

    var body: some View {
        let lost = indicator == .signalLost
        Group {
            if compact {
                Image(systemName: lost ? "location.slash.fill" : "location.fill")
            } else {
                Label(lost ? "No GPS" : "Auto", systemImage: lost ? "location.slash.fill" : "location.fill")
                    .labelStyle(.titleAndIcon)
            }
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(lost ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(.fill.tertiary, in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(lost ? "No GPS signal. Showing the last confirmed station." : "Automatic tracking on")
    }
}

/// Quiet marker that journey data is simulated.
struct DemoBadge: View {
    var body: some View {
        Text("DEMO")
            .font(.caption2.weight(.semibold))
            .tracking(0.6)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.fill.tertiary, in: Capsule())
            .accessibilityLabel("Demo, simulated progress")
    }
}

extension AnyTransition {
    /// New station text slides up into place; plain fade with Reduce Motion.
    static func stationChange(reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .opacity : .push(from: .bottom)
    }

    /// Optional secondary rows (interchange hints) fade and settle in.
    static func secondaryInfo(reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top))
    }
}

extension Animation {
    /// The default motion for journey updates: quick, no bounce.
    static func journeyUpdate(reduceMotion: Bool) -> Animation {
        reduceMotion ? .linear(duration: 0.15) : .spring(duration: 0.45, bounce: 0)
    }
}
