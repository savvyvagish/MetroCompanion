//
//  ProgressControlsView.swift
//  MetroCompanion
//

import SwiftUI

/// How the rider moves the journey along: a manual confirmation (always
/// available), optional automatic tracking, and optional notifications.
/// Nothing here advances on a timer.
struct ProgressControlsView: View {
    let journey: JourneyProgress

    @Environment(JourneyController.self) private var journeys
    @State private var confirmUndo = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Progress", trailing: journeys.automaticTrackingEnabled ? "Automatic" : "Manual")

            VStack(alignment: .leading, spacing: 14) {
                if journeys.automaticTrackingEnabled {
                    TrackingStatusView(journey: journey)
                    Divider()
                }

                if let target = confirmationTarget {
                    Button {
                        Task {
                            if journey.timing?.hasETA == true {
                                await journeys.confirmNextMilestone()
                            } else {
                                await journeys.confirmArrivalAtNextStop()
                            }
                        }
                    } label: {
                        Label("I'm at \(target)", systemImage: "checkmark")
                            .frame(maxWidth: .infinity)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    .buttonStyle(journeys.automaticTrackingEnabled ? AnyPrimitiveButtonStyle(.glass) : AnyPrimitiveButtonStyle(.glassProminent))
                    .controlSize(.large)
                    .accessibilityHint("Confirms you are at \(target)")
                }

                Button {
                    confirmUndo = true
                } label: {
                    Label("Undo last confirmation", systemImage: "arrow.uturn.backward")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                .disabled(!journey.canUndo)
                .confirmationDialog("Go back to \(previousStopName)?", isPresented: $confirmUndo, titleVisibility: .visible) {
                    Button("Go Back") { Task { await journeys.undoLastArrival() } }
                    Button("Cancel", role: .cancel) {}
                }

                Divider()

                trackingToggles
                notificationToggle
            }
            .card()

            Text(footnote)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
        }
    }

    /// The next change station (or destination) when the journey has an ETA, otherwise the next station.
    private var confirmationTarget: String? {
        if journey.timing?.hasETA == true, let next = journey.timingSnapshot(at: .now)?.next {
            return next.stationName
        }
        return journey.nextStop?.station.name
    }

    private var previousStopName: String {
        journey.currentStopIndex > 0 ? journey.route.stops[journey.currentStopIndex - 1].station.name : journey.route.origin.name
    }

    private var footnote: String {
        let base = journeys.automaticTrackingEnabled
            ? "Automatic tracking uses your phone's location, which says roughly where you are, never where the train is. Underground, stations often can't be detected; your last confirmed station is kept until a reliable fix returns."
            : "Confirming is optional; it keeps change guidance and the ETA in step with you. Tap a stop below to confirm an earlier station. The app never knows where the train is."
        return journey.isDemo ? "Demo station data. " + base : base
    }

    // MARK: Tracking

    private var trackingToggles: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: Binding(
                get: { journeys.automaticTrackingEnabled },
                set: { enabled in Task { await journeys.setAutomaticTracking(enabled) } }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Automatic station detection (optional)")
                    Text("Confirms stations from your location as you pass them. Asks for location access the first time.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if journeys.automaticTrackingEnabled {
                Toggle(isOn: Binding(
                    get: { journeys.backgroundTrackingEnabled },
                    set: { journeys.setBackgroundTracking($0) }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Keep tracking when locked")
                        Text("Updates the Dynamic Island with the screen off. iOS shows the location indicator, and it uses more battery. Stops when the journey ends.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .transition(.opacity)
            }
        }
        .animation(.default, value: journeys.automaticTrackingEnabled)
    }

    // MARK: Notifications

    private var notificationToggle: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: Binding(
                get: { journeys.notificationsEnabled },
                set: { enabled in Task { await journeys.setNotifications(enabled) } }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Notify me before changes and arrival")
                    Text("When the next stop is a line change or your destination. Based on confirmed progress, not on timing.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if journeys.notificationsDenied {
                Label("Notifications are off for MetroCompanion in Settings.", systemImage: "bell.slash")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        }
    }
}

/// Type-erases the two glass button styles so the confirm button can switch prominence.
private struct AnyPrimitiveButtonStyle: PrimitiveButtonStyle {
    private let make: (Configuration) -> AnyView
    init<S: PrimitiveButtonStyle>(_ style: S) { make = { AnyView(style.makeBody(configuration: $0)) } }
    func makeBody(configuration: Configuration) -> some View { make(configuration) }
}
