//
//  RouteCard.swift
//  MetroCompanion
//

import SwiftUI

/// Summary of a planned route: duration, stops and changes, then one row per leg.
struct RouteCard: View {
    let route: Route
    /// `nil` when no duration can be derived (e.g. a hop with no scheduled trips).
    let duration: RouteDuration?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(duration?.text ?? "Route")
                        .font(.title2.weight(.semibold))
                        .contentTransition(.numericText())
                    Text(route.stopsAndChangesText)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }

            LineStrip(legs: route.legs)

            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(route.legs.enumerated()), id: \.offset) { _, leg in
                    LegSummaryRow(leg: leg)
                }
            }

            Text(duration?.caption ?? "No scheduled duration available for this route")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .card()
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilitySummary)
    }

    private var accessibilitySummary: String {
        var text = "\(route.origin.name) to \(route.destination.name). "
        if let duration { text += "\(ApproximateDuration.spoken(seconds: duration.seconds).capitalized(with: nil)), \(duration.caption). " }
        text += route.stopsAndChangesText + ". "
        text += route.legs.map { leg in
            leg.line.isWalking
                ? "Walk to \(leg.stations.last!.name)"
                : "\(leg.line.name) from \(leg.stations.first!.name) to \(leg.stations.last!.name)"
        }.joined(separator: ", then ")
        return text
    }
}

/// "● Yellow Line   9 stops" over "Hauz Khas → Rajiv Chowk".
struct LegSummaryRow: View {
    let leg: RouteLeg

    var body: some View {
        if leg.line.isWalking {
            Label("Walk to \(leg.stations.last!.name)", systemImage: "figure.walk")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    LineIndicator(name: leg.line.name, color: leg.line.color, font: .subheadline.weight(.semibold))
                    Spacer()
                    Text("\(leg.stations.count - 1) \(leg.stations.count == 2 ? "stop" : "stops")")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Text("\(leg.stations.first!.name) → \(leg.stations.last!.name)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 14)
            }
        }
    }
}

extension Route {
    /// e.g. "12 stops · 1 change"
    var stopsAndChangesText: String {
        let stops = "\(numberOfStops) \(numberOfStops == 1 ? "stop" : "stops")"
        let changes = switch numberOfChanges {
        case 0: "no changes"
        case 1: "1 change"
        case let n: "\(n) changes"
        }
        return "\(stops) · \(changes)"
    }

    /// e.g. "Change at Rajiv Chowk for Blue Line" or "Walk from Noida Sec-52 to Noida Sector 51".
    var firstChangeDescription: String? {
        guard let first = interchanges.first else { return nil }
        if first.line.isWalking, first.index + 1 < stops.count {
            return "Walk from \(first.station.name) to \(stops[first.index + 1].station.name)"
        }
        return "Change at \(first.station.name) for \(first.line.name)"
    }
}

/// Proportional coloured bar showing each leg's share of the journey.
struct LineStrip: View {
    let legs: [RouteLeg]

    var body: some View {
        GeometryReader { proxy in
            let total = max(legs.reduce(0) { $0 + $1.stations.count - 1 }, 1)
            let gaps = CGFloat(legs.count - 1) * 3
            HStack(spacing: 3) {
                ForEach(Array(legs.enumerated()), id: \.offset) { _, leg in
                    Capsule()
                        .fill(leg.line.isWalking ? AnyShapeStyle(.quaternary) : AnyShapeStyle(leg.line.color))
                        .frame(width: max(6, (proxy.size.width - gaps) * CGFloat(leg.stations.count - 1) / CGFloat(total)))
                }
            }
        }
        .frame(height: 5)
        .accessibilityHidden(true)
    }
}
