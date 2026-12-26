//
//  JourneyDetailView.swift
//  MetroCompanion
//

import SwiftUI

struct JourneyDetailView: View {
    let route: Route

    @Environment(PlannerModel.self) private var planner
    @Environment(JourneyController.self) private var journeys
    @Environment(AppRouter.self) private var router
    @State private var isStarting = false
    @State private var confirmReplace = false

    private var isActiveRoute: Bool { journeys.journey?.route == route }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                header
                if planner.timetable != nil {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionHeader(title: "Journey Times", trailing: "Static timetable, not live")
                        TimetableCard(route: route)
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "Stops", trailing: route.stopsAndChangesText)
                    StationTimelineView(route: route, currentIndex: isActiveRoute ? journeys.journey?.currentStopIndex : nil)
                        .card(padding: 14)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 4)
            .padding(.bottom, 24)
        }
        .background(Color.groupedBackground)
        .navigationTitle("Journey")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .safeAreaBar(edge: .bottom) { actionBar }
        .confirmationDialog("Replace current journey?", isPresented: $confirmReplace, titleVisibility: .visible) {
            Button("End Current and Start New") { start() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You have a journey in progress to \(journeys.journey?.route.destination.name ?? "another station").")
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(route.origin.name)
                    .font(.title2.weight(.bold))
                Text("to \(route.destination.name)")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(route.origin.name) to \(route.destination.name)")

            VStack(alignment: .leading, spacing: 8) {
                LineStrip(legs: route.legs)
                Text(summaryLine)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            if planner.isDemoData {
                DemoNotice(message: planner.routeSourceNote)
            } else {
                Text(planner.routeSourceNote)
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// "≈ 41 min · 12 stops · 1 change"
    private var summaryLine: String {
        let duration = planner.duration(for: route).map { "\($0.text) · " } ?? ""
        return duration + route.stopsAndChangesText
    }

    private var actionBar: some View {
        Group {
            if isActiveRoute {
                Button {
                    router.showActiveJourney()
                } label: {
                    Text("View Active Journey").frame(maxWidth: .infinity)
                }
                .primaryActionStyle()
            } else {
                Button {
                    if journeys.hasActiveJourney { confirmReplace = true } else { start() }
                } label: {
                    HStack(spacing: 8) {
                        if isStarting { ProgressView() }
                        Text("Start Journey")
                    }
                    .frame(maxWidth: .infinity)
                }
                .primaryActionStyle()
                .disabled(isStarting)
                .accessibilityHint("Starts a simulated journey and a Live Activity")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
    }

    private func start() {
        isStarting = true
        Task {
            // The plan uses the same departure time and timetable the card above shows.
            await journeys.start(route: route, isDemo: planner.isDemoData, timing: planner.timingPlan(for: route))
            isStarting = false
            router.showActiveJourney()
        }
    }
}
