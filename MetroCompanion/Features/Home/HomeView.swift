//
//  HomeView.swift
//  MetroCompanion
//

import SwiftUI

struct HomeView: View {
    @Environment(PlannerModel.self) private var planner
    @Environment(JourneyController.self) private var journeys
    @Environment(AppRouter.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showingDataSource = false

    var body: some View {
        @Bindable var router = router
        NavigationStack(path: $router.path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    if let journey = journeys.journey {
                        ActiveJourneyBanner(journey: journey)
                            .transition(.opacity)
                    }
                    content
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 32)
                .animation(.journeyUpdate(reduceMotion: reduceMotion), value: journeys.journey?.id)
            }
            .background(Color.groupedBackground)
            .navigationTitle("MetroCompanion")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showingDataSource = true
                    } label: {
                        Label("Data Source", systemImage: "info.circle")
                    }
                    .disabled(planner.data == nil)
                }
            }
            .sheet(isPresented: $showingDataSource) {
                if let data = planner.data { DataSourceView(data: data) }
            }
            .navigationDestination(for: AppDestination.self) { destination in
                switch destination {
                case .routeDetail(let route): JourneyDetailView(route: route)
                case .activeJourney: ActiveJourneyView()
                }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch planner.loadState {
        case .loading:
            VStack(spacing: 12) {
                ProgressView()
                Text("Loading stations and timetable…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 280)
        case .failed(let message):
            ContentUnavailableView {
                Label("Stations Unavailable", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Try Again") { Task { await planner.load() } }
                    .buttonStyle(.glassProminent)
            }
            .padding(.top, 40)
        case .loaded(let data):
            VStack(alignment: .leading, spacing: 10) {
                StationSelectionCard()
                Group {
                    if data.network.source.isDemo {
                        DemoNotice(message: "Sample of three lines, not official DMRC data.")
                    } else {
                        DataSourceNotice(data: data)
                    }
                }
                .padding(.horizontal, 4)
            }
            routeSection
        }
    }

    @ViewBuilder
    private var routeSection: some View {
        switch planner.routeResult {
        case nil:
            ContentUnavailableView(
                "Where to?",
                systemImage: "tram",
                description: Text("Choose a starting station and a destination.")
            )
            .padding(.top, 24)
        case .failure(let error):
            ContentUnavailableView(
                "No Route",
                systemImage: "point.topleft.down.to.point.bottomright.curvepath",
                description: Text(error.message)
            )
            .padding(.top, 24)
        case .success(let route):
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Route")
                NavigationLink(value: AppDestination.routeDetail(route)) {
                    RouteCard(route: route, duration: planner.duration(for: route))
                }
                .buttonStyle(.plain)
                .accessibilityHint("Shows every stop and Start Journey")
            }
            .id(route.id)
            .transition(.opacity)
        }
    }
}
