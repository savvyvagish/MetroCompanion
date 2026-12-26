//
//  JourneyTimingHeroView.swift
//  MetroCompanion
//

import SwiftUI

/// The in-app counterpart of the Live Activity, built from the same
/// `JourneyETAContent`: the next change (or the destination) and how long until
/// it, measured from the last confirmed station. Re-read each minute only to
/// notice an out-of-date estimate; the clock never moves the journey.
struct JourneyTimingHeroView: View {
    let journey: JourneyProgress

    @Environment(JourneyController.self) private var journeys
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isRecalculating = false

    var body: some View {
        TimelineView(.everyMinute) { context in
            if let eta = journey.etaContent(now: context.date) {
                content(eta)
            }
        }
    }

    private func content(_ eta: JourneyETAContent) -> some View {
        let state = journey.activityState
        let lineColor = journey.currentLine.isWalking ? Color.secondary : journey.currentLine.color
        return VStack(alignment: .leading, spacing: 18) {
            HStack {
                LineIndicator(name: state.lineName, color: lineColor, font: .subheadline.weight(.semibold))
                    .id(state.lineName)
                    .transition(.opacity)
                Spacer()
                BasisBadge(label: eta.basisLabel, approximate: eta.basisLabel != "Scheduled")
                if journey.isDemo { DemoBadge() }
                if let indicator = journeys.tracking.liveIndicator { TrackingIndicatorBadge(indicator: indicator) }
            }

            HStack(alignment: .firstTextBaseline, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    StationNameText(name: eta.primaryTitle ?? journey.route.destination.name,
                                    font: .title.weight(.bold), reduceMotion: reduceMotion)
                    Group {
                        if let change = eta.nextChange {
                            HStack(spacing: 6) {
                                LineIndicator(name: change.toLineName, color: Color(hex: change.toLineColorHex), font: .title3.weight(.medium))
                                Text("·").foregroundStyle(.secondary)
                                Text(eta.primaryDurationText).foregroundStyle(.secondary).monospacedDigit()
                            }
                        } else {
                            Text("Destination").foregroundStyle(.secondary)
                        }
                    }
                    .font(.title3)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(eta.destinationDurationText)
                        .font(.title.weight(.bold))
                        .monospacedDigit()
                        .contentTransition(.numericText(countsDown: true))
                    Text("to destination")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)

            VStack(spacing: 8) {
                JourneyProgressRail(progress: state.progress, color: lineColor, trackHeight: 5, knobSize: 16)
                HStack(alignment: .firstTextBaseline) {
                    Text(checkpointText(eta))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 12)
                    Text(journey.route.destination.name).fontWeight(.semibold)
                }
                .font(.footnote)
                .lineLimit(1)
            }

            if eta.mayBeOutOfDate {
                recalculationPrompt
                    .transition(.secondaryInfo(reduceMotion: reduceMotion))
            } else if eta.laterChanges > 0, let later = laterChangesText {
                Label(later, systemImage: "arrow.triangle.swap")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .card(padding: 20)
        .animation(.journeyUpdate(reduceMotion: reduceMotion), value: eta)
    }

    private func checkpointText(_ eta: JourneyETAContent) -> String {
        let base = journey.arrivals.isEmpty ? "Estimated from \(eta.checkpointName)" : "From \(eta.checkpointName) (confirmed)"
        return eta.excludesWaiting ? base + " · excl. waiting" : base
    }

    private var laterChangesText: String? {
        guard let snapshot = journey.timingSnapshot(at: .now), !snapshot.laterChanges.isEmpty else { return nil }
        return "Then change at " + snapshot.laterChanges.map(\.stationName).joined(separator: ", ")
    }

    private var recalculationPrompt: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("The expected time for the next stop has passed and it hasn't been confirmed, so this estimate may no longer apply.",
                  systemImage: "clock.badge.exclamationmark")
                .font(.subheadline)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                isRecalculating = true
                Task {
                    await journeys.recalculateTiming()
                    isRecalculating = false
                }
            } label: {
                Label("Recalculate from \(journey.currentStop.station.name)", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.glass)
            .disabled(isRecalculating)
        }
    }
}
