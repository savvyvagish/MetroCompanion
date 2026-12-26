//
//  JourneyIslandViews.swift
//  MetroCompanionWidget
//

import SwiftUI
import WidgetKit

typealias JourneyState = MetroJourneyAttributes.ContentState

extension JourneyState {
    /// Line colour lifted for legibility on the Dynamic Island's black background.
    var islandLineColor: Color { .onDarkBackground(hex: lineColorHex) }
}

// MARK: - Compact

/// Leading: the line's colour on a metro glyph. Identity only, no text.
struct CompactLineGlyph: View {
    let state: JourneyState

    var body: some View {
        Image(systemName: "tram.fill")
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(state.islandLineColor)
            .accessibilityLabel(state.lineName)
    }
}

/// Trailing: one number, the stops left. "12 stops" when it fits, otherwise "12".
struct CompactRemaining: View {
    let state: JourneyState

    var body: some View {
        Group {
            if state.hasArrived {
                Image(systemName: "checkmark")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(state.islandLineColor)
            } else {
                ViewThatFits(in: .horizontal) {
                    countLabel(withUnit: true)
                    countLabel(withUnit: false)
                }
            }
        }
        .accessibilityLabel(state.hasArrived ? "Arrived" : "\(state.remainingStops) \(state.remainingStopsText) left")
    }

    private func countLabel(withUnit: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            Text("\(state.remainingStops)")
                .font(.system(size: 15, weight: .semibold))
                .monospacedDigit()
                .contentTransition(.numericText(countsDown: true))
            if withUnit {
                Text(state.remainingStopsText)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
        .fixedSize()
    }
}

// MARK: - Minimal

/// A progress ring in the line colour with the stops-left count inside.
struct MinimalProgress: View {
    let state: JourneyState

    var body: some View {
        Gauge(value: state.progress) {
            Image(systemName: "tram.fill")
        } currentValueLabel: {
            if state.hasArrived {
                Image(systemName: "checkmark")
            } else {
                Text("\(state.remainingStops)")
                    .monospacedDigit()
                    .contentTransition(.numericText(countsDown: true))
            }
        }
        .gaugeStyle(.accessoryCircularCapacity)
        .tint(state.islandLineColor)
        .accessibilityLabel(state.hasArrived ? "Arrived" : "\(state.remainingStops) \(state.remainingStopsText) left")
    }
}

// MARK: - Expanded regions

/// Leading: line indicator, aligned with the trailing count.
struct IslandLineLabel: View {
    let state: JourneyState

    var body: some View {
        LineIndicator(name: state.lineShortName, color: state.islandLineColor, font: .subheadline.weight(.semibold))
            .id(state.lineShortName)
            .transition(.opacity)
            .padding(.leading, 6)
            .accessibilityLabel(state.lineName)
    }
}

/// Trailing: stops left, or arrival.
struct IslandRemainingLabel: View {
    let state: JourneyState

    var body: some View {
        Group {
            if state.hasArrived {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(state.islandLineColor)
                    .accessibilityLabel("Arrived")
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text("\(state.remainingStops)")
                        .monospacedDigit()
                        .contentTransition(.numericText(countsDown: true))
                    Text(state.remainingStopsText)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .font(.subheadline.weight(.semibold))
        .lineLimit(1)
        .padding(.trailing, 6)
        .accessibilityElement(children: .combine)
    }
}

/// Bottom: station and next step (with the demo control beside them), then
/// progress to the destination. Kept to two rows: the expanded island is
/// capped at 160 pt and leaves roughly 90 pt for this region.
struct IslandExpandedBottom: View {
    let attributes: MetroJourneyAttributes
    let state: JourneyState

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    StationNameText(name: state.currentStationName, font: .title3.weight(.semibold), reduceMotion: reduceMotion)
                    HStack(spacing: 6) {
                        Text(state.hasArrived ? "You've arrived" : (state.secondaryLine ?? " "))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .id(state.secondaryLine)
                            .transition(.opacity)
                        if attributes.isDemo {
                            DemoBadge().layoutPriority(1)
                        }
                        if let tracking = state.tracking {
                            TrackingIndicatorBadge(indicator: tracking, compact: true).layoutPriority(1)
                        }
                    }
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                ConfirmArrivalButton(attributes: attributes, state: state, style: .icon(tint: state.islandLineColor))
            }

            HStack(spacing: 10) {
                JourneyProgressRail(progress: state.progress, color: state.islandLineColor, trackHeight: 4, knobSize: 11)
                if !state.hasArrived {
                    Text(attributes.destinationName)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .frame(maxWidth: 130, alignment: .trailing)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel("To \(attributes.destinationName)")
                }
            }

        }
        .padding(.horizontal, 6)
        .padding(.top, 2)
        .animation(.journeyUpdate(reduceMotion: reduceMotion), value: state)
    }
}
