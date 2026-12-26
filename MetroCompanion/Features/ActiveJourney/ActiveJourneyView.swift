//
//  ActiveJourneyView.swift
//  MetroCompanion
//

import SwiftUI

struct ActiveJourneyView: View {
    @Environment(JourneyController.self) private var journeys
    @Environment(AppRouter.self) private var router
    @State private var confirmCancel = false
    @State private var stopToConfirm: RouteStop?

    var body: some View {
        Group {
            if let journey = journeys.journey {
                content(journey)
            } else {
                ContentUnavailableView(
                    "No Active Journey",
                    systemImage: "tram",
                    description: Text("Plan a route and tap Start Journey.")
                )
            }
        }
        .background(Color.groupedBackground)
        .navigationTitle("Journey")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private func content(_ journey: JourneyProgress) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 10) {
                    if journey.timing?.hasETA == true, !journey.isOver {
                        JourneyTimingHeroView(journey: journey)
                    } else {
                        JourneyHeroView(journey: journey)
                    }
                    LiveActivityStatusView(status: journeys.liveActivityStatus) {
                        Task { await journeys.restartLiveActivity() }
                    }
                }

                if !journey.isOver {
                    ProgressControlsView(journey: journey)
                }

                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "Stops", trailing: journey.route.stopsAndChangesText)
                    StationTimelineView(route: journey.route, currentIndex: journey.currentStopIndex) { stop in
                        // Tapping a stop further ahead than the next one lets the rider catch up
                        // after missing a confirmation; it's a deliberate, confirmed action.
                        if !journey.isOver, stop.index > journey.currentStopIndex { stopToConfirm = stop }
                    }
                    .card(padding: 14)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 4)
            .padding(.bottom, 24)
        }
        .safeAreaBar(edge: .bottom) { bottomBar(journey) }
        .sensoryFeedback(.impact(weight: .light), trigger: journey.currentStopIndex)
        .sensoryFeedback(.success, trigger: journey.hasArrived) { _, arrived in arrived }
        .confirmationDialog("Cancel this journey?", isPresented: $confirmCancel, titleVisibility: .visible) {
            Button("Cancel Journey", role: .destructive) {
                Task {
                    await journeys.cancel()
                    router.path = []
                }
            }
            Button("Keep Going", role: .cancel) {}
        } message: {
            Text("The Live Activity will be removed from the Lock Screen and Dynamic Island.")
        }
        .confirmationDialog(
            "Mark \(stopToConfirm?.station.name ?? "this stop") as reached?",
            isPresented: Binding(get: { stopToConfirm != nil }, set: { if !$0 { stopToConfirm = nil } }),
            titleVisibility: .visible,
            presenting: stopToConfirm
        ) { stop in
            Button("I'm at \(stop.station.name)") {
                Task { await journeys.confirmArrival(atStopIndex: stop.index) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { stop in
            if stop.index > journey.currentStopIndex + 1 {
                Text("This skips \(stop.index - journey.currentStopIndex - 1) earlier \(stop.index - journey.currentStopIndex - 1 == 1 ? "stop" : "stops").")
            }
        }
    }

    @ViewBuilder
    private func bottomBar(_ journey: JourneyProgress) -> some View {
        Group {
            if journey.hasArrived {
                Button {
                    Task {
                        await journeys.finish()
                        router.path = []
                    }
                } label: {
                    Text("Done").frame(maxWidth: .infinity)
                }
                .primaryActionStyle()
            } else {
                Button(role: .destructive) {
                    confirmCancel = true
                } label: {
                    Text("Cancel Journey").frame(maxWidth: .infinity)
                }
                .secondaryActionStyle()
                .tint(.red)
                .accessibilityHint("Abandons the journey and removes the Live Activity")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
    }
}
