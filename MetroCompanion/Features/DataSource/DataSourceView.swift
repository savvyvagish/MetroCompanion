//
//  DataSourceView.swift
//  MetroCompanion
//

import SwiftUI

/// Short provenance and freshness note for static data. Full details live in `DataSourceView`.
struct DataSourceNotice: View {
    let data: TransitData

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Offline DMRC timetable · not live trains")
                .foregroundStyle(.secondary)
            if let freshness = data.freshness {
                Label(freshness.summary, systemImage: freshness.status == .current ? "calendar" : "exclamationmark.circle")
                    .foregroundStyle(freshness.status == .current ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
            }
        }
        .font(.footnote)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

/// Provenance, counts and data-quality findings for the loaded dataset.
struct DataSourceView: View {
    let data: TransitData
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("Source", value: sourceName)
                    LabeledContent("Stations", value: "\(data.network.stations.count)")
                    LabeledContent("Lines", value: "\(data.network.lines.count)")
                } footer: {
                    Text("All data is bundled and works offline. Schedules are published timetables, not live train positions.")
                }

                if let freshness = data.freshness {
                    Section {
                        LabeledContent("Version", value: freshness.versionText)
                        if let validity = freshness.validityText {
                            LabeledContent("Valid", value: validity)
                        }
                        LabeledContent("Status") {
                            Text(statusText(freshness.status))
                                .foregroundStyle(freshness.status == .current ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
                        }
                    } header: {
                        Text("Timetable Freshness")
                    } footer: {
                        Text(freshnessFooter(freshness))
                    }
                }

                if let diagnostics = data.diagnostics {
                    Section("Parsed Records") {
                        count("Stops", diagnostics.stopCount)
                        count("Routes", diagnostics.routeCount)
                        count("Trips", diagnostics.tripCount)
                        count("Stop times", diagnostics.stopTimeCount)
                        count("Services", diagnostics.serviceCount)
                        count("Shapes", diagnostics.shapeCount)
                    }
                    Section {
                        if diagnostics.issues.isEmpty {
                            Text("No issues found.")
                        }
                        ForEach(Array(diagnostics.issues.sorted { $0.severity > $1.severity }.enumerated()), id: \.offset) { _, issue in
                            IssueRow(issue: issue)
                        }
                    } header: {
                        Text("Data Quality")
                    } footer: {
                        Text("Found while loading the bundled GTFS files. Warnings affect which journeys can be scheduled.")
                    }
                }
            }
            .navigationTitle("Data Source")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private var sourceName: String {
        switch data.network.source {
        case .demo: "Demo sample"
        case .official(let publisher, _): publisher
        }
    }

    private func statusText(_ status: TimetableFreshness.Status) -> String {
        switch status {
        case .current: "Current"
        case .expired: "Expired"
        case .notYetValid: "Not yet in effect"
        case .unknown: "Unknown"
        }
    }

    private func freshnessFooter(_ freshness: TimetableFreshness) -> String {
        var text = freshness.version == nil
            ? "The feed doesn't include feed_info.txt, so its publication date and version are unknown. "
            : ""
        if let source = freshness.validitySource {
            text += "Validity dates come from \(source.rawValue). "
        }
        if freshness.status == .expired {
            text += "Scheduled times use the last published timetable and may not match today's service."
        }
        return text
    }

    private func count(_ title: String, _ value: Int) -> some View {
        LabeledContent(title, value: value.formatted())
    }
}

private struct IssueRow: View {
    let issue: GTFSIssue

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(issue.message)
                    .font(.subheadline)
                if let file = issue.file {
                    Text(issue.line.map { "\(file), line \($0)" } ?? file)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } icon: {
            Image(systemName: symbol)
                .foregroundStyle(tint)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(issue.severity.rawValue): \(issue.message)")
    }

    private var symbol: String {
        switch issue.severity {
        case .error: "xmark.octagon.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .info: "info.circle"
        }
    }

    private var tint: Color {
        switch issue.severity {
        case .error: .red
        case .warning: .orange
        case .info: .secondary
        }
    }
}
