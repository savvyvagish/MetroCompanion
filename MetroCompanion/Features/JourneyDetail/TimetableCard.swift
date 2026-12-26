//
//  TimetableCard.swift
//  MetroCompanion
//

import SwiftUI

/// ETA and change times for the selected route, from the static timetable.
/// Shows exactly the plan a started journey (and its Live Activity) will use.
struct TimetableCard: View {
    let route: Route

    @Environment(PlannerModel.self) private var planner
    @State private var plan: JourneyTimingPlan?

    private struct Query: Equatable {
        let routeID: String
        let departure: Date?
        let choice: TimetableChoice
    }

    var body: some View {
        @Bindable var planner = planner
        VStack(alignment: .leading, spacing: 14) {
            controls
            Divider()
            Group {
                if let plan {
                    TimingPlanSummary(plan: plan, route: route)
                } else {
                    ProgressView("Checking timetable…").frame(maxWidth: .infinity)
                }
            }
            .animation(.default, value: plan)
        }
        .card()
        .task(id: Query(routeID: route.id, departure: planner.departureTime, choice: planner.timetableChoice)) {
            await recalculate()
        }
    }

    private var controls: some View {
        @Bindable var planner = planner
        return VStack(spacing: 6) {
            LabeledContent("Timetable") {
                Picker("Timetable", selection: $planner.timetableChoice) {
                    Text("For the travel date").tag(TimetableChoice.automatic)
                    ForEach(planner.timetable?.serviceIDs ?? [], id: \.self) { service in
                        Text("\(Timetable.displayName(forService: service)) pattern").tag(TimetableChoice.pattern(serviceID: service))
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
            }
            HStack {
                DatePicker("Leave", selection: Binding(
                    get: { planner.departureTime ?? .now },
                    set: { planner.departureTime = $0 }
                ), displayedComponents: [.date, .hourAndMinute])
                if planner.departureTime != nil {
                    Button("Now") { planner.departureTime = nil }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                }
            }
        }
        .font(.subheadline)
    }

    private func recalculate() async {
        let engine = planner.timingEngine
        let departure = planner.departureTime ?? .now
        let choice = planner.timetableChoice
        let route = route
        // Scans ~120k timetable connections a few times; keep it off the main actor.
        plan = await Task.detached(priority: .userInitiated) {
            engine.plan(route: route, departure: departure, choice: choice)
        }.value
    }
}

/// The timing plan as text: departure and arrival, each change, and the caveats.
struct TimingPlanSummary: View {
    let plan: JourneyTimingPlan
    let route: Route

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let eta = plan.estimatedArrival {
                header(eta: eta)
                ForEach(plan.milestones) { milestone in
                    MilestoneRow(milestone: milestone, basis: plan.basis)
                }
            } else {
                Label("No ETA available", systemImage: "clock.badge.questionmark")
                    .font(.subheadline.weight(.semibold))
            }
            if let note = plan.note {
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func header(eta: Date) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Group {
                    if let first = plan.firstDeparture {
                        Text("\(first, format: .dateTime.hour().minute()) → \(eta, format: .dateTime.hour().minute())")
                    } else {
                        Text("Arrive ≈ \(eta, format: .dateTime.hour().minute())")
                    }
                }
                .font(.title2.weight(.semibold))
                .monospacedDigit()
                .contentTransition(.numericText())
                Spacer()
                BasisBadge(label: plan.basisLabel, approximate: plan.basis != .scheduled)
            }
            Text(durationText(eta: eta))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    /// "~12m total · first train in ~3m", from the plan's segments.
    private func durationText(eta: Date) -> String {
        guard let total = plan.totalSeconds else { return "" }
        var text = "\(ApproximateDuration.format(seconds: total)) total"
        if let wait = plan.segments.first(where: { $0.kind == .wait }), wait.seconds >= 60 {
            text += " · first train in \(ApproximateDuration.format(seconds: wait.seconds))"
        }
        if plan.excludesWaiting { text += " · waiting not included" }
        return text
    }
}

private struct MilestoneRow: View {
    let milestone: JourneyMilestone
    let basis: JourneyTimingPlan.Basis

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(milestone.toLineColorHex.map { Color(hex: $0) } ?? .primary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        switch milestone.kind {
        case .lineChange, .trainChange: "arrow.triangle.swap"
        case .walk: "figure.walk"
        case .destination: "mappin.circle.fill"
        }
    }

    private var title: String {
        switch milestone.kind {
        case .lineChange: "Change at \(milestone.stationName) to \(milestone.toLineName ?? "next line")"
        case .trainChange: "Change trains at \(milestone.stationName) (\(milestone.toLineName ?? "same line"))"
        case .walk: "Walk to \(milestone.walkToStationName ?? "the next station") for \(milestone.toLineName ?? "the next line")"
        case .destination: "Arrive at \(milestone.stationName)"
        }
    }

    private var detail: String {
        let arrive = milestone.arrival.formatted(.dateTime.hour().minute())
        let prefix = basis == .typicalRunTimes ? "≈ " : ""
        switch milestone.kind {
        case .destination:
            return "\(prefix)\(arrive)"
        case .walk:
            // Walking time isn't in the data (the transfer is inferred), so it isn't shown on its own.
            if let connecting = milestone.connectingDeparture {
                return "Arrive \(arrive) · next train \(connecting.formatted(.dateTime.hour().minute())) · walking time not in the data"
            }
            return "Arrive \(prefix)\(arrive) · walking time not in the data"
        case .lineChange, .trainChange:
            if let connecting = milestone.connectingDeparture {
                return "Arrive \(arrive) · next train \(connecting.formatted(.dateTime.hour().minute()))"
            }
            return "Arrive \(prefix)\(arrive)"
        }
    }
}

/// Small label saying where times come from: "Scheduled", "Timetable pattern", "Approximate".
struct BasisBadge: View {
    let label: String
    var approximate = false

    var body: some View {
        Text(label.uppercased())
            .font(.caption2.weight(.semibold))
            .tracking(0.5)
            .foregroundStyle(approximate ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.fill.tertiary, in: Capsule())
            .accessibilityLabel("Times: \(label)")
    }
}
