//
//  JourneyTimingViews.swift
//  MetroCompanionWidget
//
//  ETA-first Live Activity: the next change (or the destination) and the
//  remaining time. Durations are estimates from the last confirmed station,
//  summed from the remaining journey segments; they're written as "~13m" and
//  don't tick down with the clock. When the next milestone's expected time has
//  passed, the system marks the activity stale and it says so.
//

import AppIntents
import SwiftUI
import WidgetKit

// MARK: - Building blocks

/// The line to change to: coloured dot plus name.
struct TargetLine: View {
    let change: JourneyETAContent.Change
    var onDark = false
    var font: Font = .subheadline.weight(.semibold)

    var body: some View {
        LineIndicator(
            name: change.toLineName,
            color: onDark ? .onDarkBackground(hex: change.toLineColorHex) : Color(hex: change.toLineColorHex),
            font: font
        )
    }
}

/// Shown instead of a duration once the expected time has passed without a confirmation.
struct OutOfDateNote: View {
    var body: some View {
        Label("Estimate out of date · open to update", systemImage: "clock.badge.exclamationmark")
            .foregroundStyle(.orange)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
    }
}

/// Small label for the timing basis, e.g. "SCHEDULED", "APPROX.".
struct BasisChip: View {
    let label: String
    let approximate: Bool

    var body: some View {
        Text(approximate ? "APPROX." : label.uppercased())
            .font(.caption2.weight(.semibold))
            .tracking(0.4)
            .lineLimit(1)
            .foregroundStyle(approximate ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.fill.tertiary, in: Capsule())
            .accessibilityLabel("\(label) estimate, not live")
    }
}

/// "● Pink Line · ~13m", or "~31m" when no change remains.
private struct PrimaryDetail: View {
    let eta: JourneyETAContent
    let outOfDate: Bool
    var onDark = false

    var body: some View {
        Group {
            if outOfDate {
                OutOfDateNote()
            } else if let change = eta.nextChange {
                HStack(spacing: 6) {
                    TargetLine(change: change, onDark: onDark, font: .subheadline.weight(.medium))
                    Text("·").foregroundStyle(.secondary)
                    Text(eta.primaryDurationText).foregroundStyle(.secondary).monospacedDigit()
                }
            } else {
                // The duration is already shown beside the title; say what this leg is instead.
                Text("Final leg").foregroundStyle(.secondary)
            }
        }
        .font(.subheadline)
        .lineLimit(1)
    }
}

// MARK: - Lock Screen

struct TimingLockScreenView: View {
    let attributes: MetroJourneyAttributes
    let state: MetroJourneyAttributes.ContentState
    let eta: JourneyETAContent
    let isStale: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var outOfDate: Bool { isStale || eta.mayBeOutOfDate }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                LineIndicator(name: state.lineName, color: Color(hex: state.lineColorHex))
                    .id(state.lineName)
                    .transition(.opacity)
                Spacer(minLength: 8)
                BasisChip(label: eta.basisLabel, approximate: eta.isApproximate)
                if let tracking = state.tracking { TrackingIndicatorBadge(indicator: tracking, compact: true) }
                ConfirmMilestoneButton(attributes: attributes, state: state)
            }
            .frame(height: 26)

            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    StationNameText(name: eta.primaryTitle ?? attributes.destinationName,
                                    font: .title3.weight(.semibold), reduceMotion: reduceMotion)
                    PrimaryDetail(eta: eta, outOfDate: outOfDate)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 3) {
                    Text(eta.destinationDurationText)
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                        .contentTransition(.numericText(countsDown: true))
                    Text("to destination")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilitySummary)

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if eta.nextChange != nil { // otherwise the title is already the destination
                    Text(attributes.destinationName)
                        .fontWeight(.semibold)
                        .lineLimit(1)
                        .layoutPriority(1)
                }
            }
            .font(.caption)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .animation(.journeyUpdate(reduceMotion: reduceMotion), value: state)
    }

    private var footnote: String {
        switch eta.laterChanges {
        case 0: eta.excludesWaiting ? "From \(eta.checkpointName) · excl. waiting" : "From \(eta.checkpointName)"
        case 1: "Then 1 more change"
        case let n: "Then \(n) more changes"
        }
    }

    private var accessibilitySummary: String {
        var parts: [String] = []
        if let change = eta.nextChange, let title = eta.primaryTitle {
            parts.append("\(title), to \(change.toLineName), in \(ApproximateDuration.spoken(seconds: change.secondsFromCheckpoint))")
        }
        parts.append("\(ApproximateDuration.spoken(seconds: eta.secondsToDestination)) to \(attributes.destinationName), estimated from \(eta.checkpointName)")
        if outOfDate { parts.append("The estimate may be out of date; open the app to update") }
        parts.append("\(eta.basisLabel) estimate, not live")
        return parts.joined(separator: ". ")
    }
}

// MARK: - Dynamic Island

/// Expanded trailing: approximate time to the destination.
struct IslandArrivalLabel: View {
    let eta: JourneyETAContent

    var body: some View {
        Text(eta.destinationDurationText)
            .font(.subheadline.weight(.semibold))
            .monospacedDigit()
            .contentTransition(.numericText(countsDown: true))
            .lineLimit(1)
            .padding(.trailing, 6)
            .accessibilityLabel("\(ApproximateDuration.spoken(seconds: eta.secondsToDestination)) to destination")
    }
}

/// Expanded bottom: the next change (or the destination), how long until it, and what follows.
/// Two short rows plus one caption row, within the ~90 pt the bottom region gets.
struct IslandTimingBottom: View {
    let attributes: MetroJourneyAttributes
    let state: MetroJourneyAttributes.ContentState
    let eta: JourneyETAContent
    let isStale: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    StationNameText(name: eta.primaryTitle ?? attributes.destinationName,
                                    font: .title3.weight(.semibold), reduceMotion: reduceMotion)
                    PrimaryDetail(eta: eta, outOfDate: isStale || eta.mayBeOutOfDate, onDark: true)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                ConfirmMilestoneButton(attributes: attributes, state: state, style: .icon(tint: state.islandLineColor))
            }

            HStack(spacing: 6) {
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                BasisChip(label: eta.basisLabel, approximate: eta.isApproximate)
                if attributes.isDemo { DemoBadge() }
                if let tracking = state.tracking { TrackingIndicatorBadge(indicator: tracking, compact: true) }
            }
        }
        .padding(.horizontal, 6)
        .padding(.top, 2)
        .animation(.journeyUpdate(reduceMotion: reduceMotion), value: state)
    }

    private var caption: String {
        guard eta.nextChange != nil else { return "From \(eta.checkpointName)" }
        let more = eta.laterChanges == 0 ? "" : " · \(eta.laterChanges) more change\(eta.laterChanges == 1 ? "" : "s")"
        return "Then \(attributes.destinationName)\(more)"
    }
}

/// Compact trailing: time to the next change, otherwise to the destination.
struct CompactTiming: View {
    let state: MetroJourneyAttributes.ContentState
    let eta: JourneyETAContent
    let isStale: Bool

    var body: some View {
        Group {
            if isStale || eta.mayBeOutOfDate {
                Image(systemName: "clock.badge.exclamationmark")
                    .foregroundStyle(.orange)
            } else if let change = eta.nextChange {
                Text(eta.primaryDurationText)
                    .foregroundStyle(Color.onDarkBackground(hex: change.toLineColorHex))
            } else {
                Text(eta.destinationDurationText)
            }
        }
        .font(.system(size: 15, weight: .semibold))
        .monospacedDigit()
        .contentTransition(.numericText(countsDown: true))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(maxWidth: 56)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        if let change = eta.nextChange {
            return "Change to \(change.toLineName) in \(ApproximateDuration.spoken(seconds: change.secondsFromCheckpoint)), estimated"
        }
        return "\(ApproximateDuration.spoken(seconds: eta.secondsToDestination)) to destination, estimated"
    }
}

/// Minimal: what's next, as a glyph in the relevant line colour.
struct MinimalTiming: View {
    let state: MetroJourneyAttributes.ContentState
    let eta: JourneyETAContent
    let isStale: Bool

    var body: some View {
        Group {
            if isStale || eta.mayBeOutOfDate {
                Image(systemName: "clock.badge.exclamationmark").foregroundStyle(.orange)
            } else if let change = eta.nextChange {
                Image(systemName: change.isWalk ? "figure.walk" : "arrow.triangle.swap")
                    .foregroundStyle(Color.onDarkBackground(hex: change.toLineColorHex))
            } else {
                Image(systemName: "flag.fill").foregroundStyle(state.islandLineColor)
            }
        }
        .font(.system(size: 14, weight: .semibold))
        .accessibilityLabel(eta.nextChange == nil
            ? "\(ApproximateDuration.spoken(seconds: eta.secondsToDestination)) to destination"
            : "Next change in \(ApproximateDuration.spoken(seconds: eta.primarySeconds))")
    }
}

// MARK: - Confirmation

/// "I'm here": confirms the next milestone (change station or destination)
/// without opening the app. Carries the stop it refers to so stale taps are ignored.
struct ConfirmMilestoneButton: View {
    let attributes: MetroJourneyAttributes
    let state: MetroJourneyAttributes.ContentState
    var style: ConfirmArrivalButton.Style = .capsule

    var body: some View {
        if !state.hasArrived, let eta = state.eta {
            let stopIndex = eta.primaryStopIndex ?? destinationIndex
            let name = eta.nextChange?.stationName ?? attributes.destinationName
            let intent = ConfirmArrivalIntent(journeyID: attributes.journeyID, stopIndex: stopIndex)
            Group {
                switch style {
                case .capsule:
                    Button(intent: intent) {
                        Label("I'm here", systemImage: "checkmark").font(.caption.weight(.semibold))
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
            .accessibilityLabel("I'm at \(name)")
            .accessibilityHint("Confirms you've reached \(name). The estimate is then recalculated from there.")
        }
    }

    /// The destination's stop index: current position plus the stops left.
    private var destinationIndex: Int? {
        state.currentStopIndex.map { $0 + state.remainingStops }
    }
}
