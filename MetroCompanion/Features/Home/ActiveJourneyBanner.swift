//
//  ActiveJourneyBanner.swift
//  MetroCompanion
//

import SwiftUI

/// A small version of the Live Activity that leads back to the journey.
struct ActiveJourneyBanner: View {
    let journey: JourneyProgress
    @Environment(AppRouter.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let state = journey.activityState
        Button {
            router.showActiveJourney()
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    LineIndicator(name: state.lineName, color: journey.currentLine.color)
                    if journey.isDemo { DemoBadge() }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        StationNameText(name: state.currentStationName, font: .headline, reduceMotion: reduceMotion)
                        Text(state.hasArrived ? "You've arrived" : (state.secondaryLine ?? ""))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    if !state.hasArrived {
                        Text("\(state.remainingStops) \(state.remainingStopsText)")
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                            .contentTransition(.numericText(countsDown: true))
                    }
                }
                JourneyProgressRail(progress: state.progress, color: journey.currentLine.color, trackHeight: 3, knobSize: 10)
            }
            .card()
            .animation(.journeyUpdate(reduceMotion: reduceMotion), value: journey.currentStopIndex)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Journey in progress. At \(state.currentStationName), \(state.remainingStops) stops to \(journey.route.destination.name)")
        .accessibilityHint("Opens journey progress")
    }
}
