//
//  StationSelectionCard.swift
//  MetroCompanion
//

import SwiftUI

/// From/To fields joined by a small route rail, with a swap control.
struct StationSelectionCard: View {
    @Environment(PlannerModel.self) private var planner
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var picking: Endpoint?
    @State private var swapTurns = 0

    enum Endpoint: String, Identifiable {
        case origin, destination
        var id: String { rawValue }
        var title: String { self == .origin ? "From" : "To" }
    }

    var body: some View {
        HStack(spacing: 14) {
            EndpointRail()
            VStack(spacing: 0) {
                row(.origin, station: planner.origin)
                Divider()
                row(.destination, station: planner.destination)
            }
            swapButton
        }
        .padding(.leading, 18)
        .padding(.trailing, 12)
        .padding(.vertical, 4)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .sheet(item: $picking) { endpoint in
            StationPickerView(
                title: endpoint == .origin ? "Starting Station" : "Destination",
                selection: endpoint == .origin ? planner.originID : planner.destinationID,
                excluded: endpoint == .origin ? planner.destinationID : planner.originID
            ) { station in
                if endpoint == .origin { planner.originID = station.id } else { planner.destinationID = station.id }
            }
        }
    }

    private var swapButton: some View {
        Button {
            withAnimation(.journeyUpdate(reduceMotion: reduceMotion)) {
                swapTurns += 1
                planner.swapStations()
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down")
                .font(.body.weight(.semibold))
                .rotationEffect(.degrees(reduceMotion ? 0 : Double(swapTurns) * 180))
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .disabled(planner.origin == nil && planner.destination == nil)
        .sensoryFeedback(.selection, trigger: swapTurns)
        .accessibilityLabel("Swap origin and destination")
    }

    private func row(_ endpoint: Endpoint, station: Station?) -> some View {
        Button {
            picking = endpoint
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(endpoint.title)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text(station?.name ?? "Choose station")
                        .font(.body.weight(station == nil ? .regular : .semibold))
                        .foregroundStyle(station == nil ? .tertiary : .primary)
                        .lineLimit(1)
                        .id(station?.id)
                        .transition(.push(from: endpoint == .origin ? .bottom : .top))
                }
                .clipped()
                Spacer(minLength: 0)
                if let station {
                    LineDots(lines: station.lineIDs.compactMap(planner.line))
                }
            }
            .padding(.vertical, 12)
            .frame(minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(endpoint.title): \(station?.name ?? "not selected")")
        .accessibilityHint("Opens the station list")
    }
}

/// Hollow origin dot, dotted connector, solid destination dot.
private struct EndpointRail: View {
    var body: some View {
        VStack(spacing: 4) {
            Circle()
                .strokeBorder(.secondary, lineWidth: 2)
                .frame(width: 10, height: 10)
            ForEach(0..<4, id: \.self) { _ in
                Circle().fill(.tertiary).frame(width: 2.5, height: 2.5)
            }
            Circle()
                .fill(.primary)
                .frame(width: 10, height: 10)
        }
        .accessibilityHidden(true)
    }
}
