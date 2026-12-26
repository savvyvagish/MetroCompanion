//
//  JourneyLockScreenView.swift
//  MetroCompanionWidget
//

import AppIntents
import SwiftUI
import WidgetKit

/// Lock Screen / banner presentation of the journey Live Activity.
///
/// Hierarchy: station → next step → progress between origin and destination.
/// Every row has a fixed height so station changes never resize the activity.
struct JourneyLockScreenView: View {
    let attributes: MetroJourneyAttributes
    let state: MetroJourneyAttributes.ContentState

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var lineColor: Color { Color(hex: state.lineColorHex) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            VStack(alignment: .leading, spacing: 10) {
                stationRow
                progress
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilitySummary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .animation(.journeyUpdate(reduceMotion: reduceMotion), value: state)
    }

    private var header: some View {
        HStack(spacing: 8) {
            LineIndicator(name: state.lineName, color: lineColor)
                .id(state.lineName)
                .transition(.opacity)
            Spacer(minLength: 8)
            if attributes.isDemo { DemoBadge() }
            if let tracking = state.tracking {
                TrackingIndicatorBadge(indicator: tracking)
                    .transition(.opacity)
            }
            ConfirmArrivalButton(attributes: attributes, state: state)
        }
        .frame(height: 26)
    }

    private var stationRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                StationNameText(name: state.currentStationName, font: .title3.weight(.semibold), reduceMotion: reduceMotion)
                Text(state.hasArrived ? "You've arrived" : (state.secondaryLine ?? " "))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .id(state.secondaryLine)
                    .transition(.opacity)
            }
            Spacer(minLength: 8)
            RemainingStops(state: state, accent: lineColor, numberFont: .title3.weight(.semibold))
        }
    }

    /// Rail from origin to destination. The left label swaps to an upcoming change when there is one.
    private var progress: some View {
        VStack(spacing: 6) {
            JourneyProgressRail(progress: state.progress, color: lineColor)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Group {
                    if state.hasArrived {
                        Text("From \(attributes.originName)")
                            .foregroundStyle(.secondary)
                    } else if let hint = state.upcomingChangeHint {
                        Label(hint, systemImage: "arrow.triangle.swap")
                            .foregroundStyle(.primary)
                    } else {
                        Text(attributes.originName)
                            .foregroundStyle(.secondary)
                    }
                }
                .lineLimit(1)
                .id(state.hasArrived ? "arrived" : (state.upcomingChangeHint ?? attributes.originName))
                .transition(.secondaryInfo(reduceMotion: reduceMotion))
                Spacer(minLength: 8)
                if !state.hasArrived {
                    // On arrival the station name already is the destination.
                    Text(attributes.destinationName)
                        .fontWeight(.semibold)
                        .lineLimit(1)
                        .layoutPriority(1)
                }
            }
            .font(.caption)
        }
    }

    private var accessibilitySummary: String {
        var parts: [String] = []
        if state.hasArrived {
            parts.append("Arrived at \(state.currentStationName)")
        } else {
            parts.append("At \(state.currentStationName)")
            if let secondary = state.secondaryLine { parts.append(secondary.replacingOccurrences(of: " · ", with: " ")) }
            parts.append("\(state.remainingStops) \(state.remainingStopsText) to \(attributes.destinationName)")
        }
        if let hint = state.upcomingChangeHint { parts.append(hint) }
        if attributes.isDemo { parts.append("Demo, simulated progress") }
        return parts.joined(separator: ". ")
    }
}

/// Large remaining-stops count with a quiet unit; a checkmark on arrival.
struct RemainingStops: View {
    let state: MetroJourneyAttributes.ContentState
    let accent: Color
    let numberFont: Font

    var body: some View {
        VStack(alignment: .trailing, spacing: 3) {
            if state.hasArrived {
                Image(systemName: "checkmark.circle.fill")
                    .font(numberFont)
                    .foregroundStyle(accent)
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
            } else {
                Text("\(state.remainingStops)")
                    .font(numberFont)
                    .monospacedDigit()
                    .contentTransition(.numericText(countsDown: true))
            }
            Text(state.hasArrived ? " " : "\(state.remainingStopsText) left")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The manual fallback: "I've reached the next station", without opening the app.
/// It carries the stop it refers to so a double tap can't skip a station.
struct ConfirmArrivalButton: View {
    enum Style {
        /// "✓ Reached" capsule, for the Lock Screen header.
        case capsule
        /// Round icon-only button, for the expanded Dynamic Island.
        case icon(tint: Color)
    }

    let attributes: MetroJourneyAttributes
    let state: MetroJourneyAttributes.ContentState
    var style: Style = .capsule

    var body: some View {
        if !state.hasArrived, let next = state.nextStationName {
            button
                .accessibilityLabel("Reached \(next)")
                .accessibilityHint("Confirms you are at \(next).")
        }
    }

    @ViewBuilder
    private var button: some View {
        let intent = ConfirmArrivalIntent(journeyID: attributes.journeyID, stopIndex: state.nextStopIndex)
        switch style {
        case .capsule:
            Button(intent: intent) {
                Label("Reached", systemImage: "checkmark")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.small)
            .tint(.primary)
        case .icon(let tint):
            Button(intent: intent) {
                Image(systemName: "checkmark")
                    .font(.system(size: 15, weight: .bold))
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.circle)
            .tint(tint)
        }
    }
}
