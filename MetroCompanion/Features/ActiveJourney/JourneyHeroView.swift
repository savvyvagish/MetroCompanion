//
//  JourneyHeroView.swift
//  MetroCompanion
//

import SwiftUI

/// The in-app counterpart of the Live Activity: same content state, same
/// components, larger type. What you see here is what the Lock Screen shows.
struct JourneyHeroView: View {
    let journey: JourneyProgress

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(JourneyController.self) private var journeys

    var body: some View {
        let state = journey.activityState
        let lineColor = journey.currentLine.isWalking ? Color.secondary : journey.currentLine.color

        VStack(alignment: .leading, spacing: 18) {
            HStack {
                LineIndicator(name: state.lineName, color: lineColor, font: .subheadline.weight(.semibold))
                    .id(state.lineName)
                    .transition(.opacity)
                Spacer()
                if journey.isDemo { DemoBadge() }
                if let indicator = journeys.tracking.liveIndicator {
                    TrackingIndicatorBadge(indicator: indicator)
                        .transition(.opacity)
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    StationNameText(name: state.currentStationName, font: .largeTitle.weight(.bold), reduceMotion: reduceMotion)
                    Text(state.hasArrived ? "You've arrived" : (state.secondaryLine ?? " "))
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .id(state.secondaryLine)
                        .transition(.opacity)
                }
                Spacer(minLength: 8)
                remaining(state)
            }
            .accessibilityElement(children: .combine)

            VStack(spacing: 8) {
                JourneyProgressRail(progress: state.progress, color: lineColor, trackHeight: 5, knobSize: 16)
                HStack(alignment: .firstTextBaseline) {
                    Text(journey.route.origin.name)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 12)
                    Text(journey.route.destination.name)
                        .fontWeight(.semibold)
                }
                .font(.footnote)
                .lineLimit(1)
            }

            if let hint = state.upcomingChangeHint {
                Label(hint, systemImage: journey.route.hasWalkingTransfer && hint.hasPrefix("Walk") ? "figure.walk" : "arrow.triangle.swap")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .id(hint)
                    .transition(.secondaryInfo(reduceMotion: reduceMotion))
            }
        }
        .card(padding: 20)
        .animation(.journeyUpdate(reduceMotion: reduceMotion), value: journey.currentStopIndex)
    }

    @ViewBuilder
    private func remaining(_ state: MetroJourneyAttributes.ContentState) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            if state.hasArrived {
                Image(systemName: "checkmark.circle.fill")
                    .font(.largeTitle)
                    .foregroundStyle(journey.currentLine.color)
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
            } else {
                Text("\(state.remainingStops)")
                    .font(.largeTitle.weight(.bold))
                    .monospacedDigit()
                    .contentTransition(.numericText(countsDown: true))
                Text("\(state.remainingStopsText) left")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
