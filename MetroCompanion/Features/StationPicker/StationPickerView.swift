//
//  StationPickerView.swift
//  MetroCompanion
//

import SwiftUI

struct StationPickerView: View {
    let title: String
    let selection: Station.ID?
    /// The station chosen for the other endpoint; shown but not selectable.
    let excluded: Station.ID?
    let onSelect: (Station) -> Void

    @Environment(PlannerModel.self) private var planner
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var stations: [Station] { planner.searchStations(query) }

    var body: some View {
        NavigationStack {
            List(stations) { station in
                Button {
                    onSelect(station)
                    dismiss()
                } label: {
                    row(station)
                }
                .disabled(station.id == excluded)
            }
            .overlay {
                if stations.isEmpty {
                    if query.isEmpty {
                        ContentUnavailableView("No Stations", systemImage: "tram", description: Text("Station data hasn't loaded."))
                    } else {
                        ContentUnavailableView.search(text: query)
                    }
                }
            }
            .searchable(text: $query, prompt: "Search stations")
            .navigationTitle(title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func row(_ station: Station) -> some View {
        let lines = station.lineIDs.compactMap(planner.line)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(station.name)
                    .foregroundStyle(.primary)
                Text(station.id == excluded ? "Already selected" : lines.map(\.shortName).joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            LineDots(lines: lines)
            if station.id == selection {
                Image(systemName: "checkmark")
                    .foregroundStyle(Color.accentColor)
                    .fontWeight(.semibold)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(station.name), \(lines.map(\.name).joined(separator: ", "))")
        .accessibilityAddTraits(station.id == selection ? .isSelected : [])
    }
}
