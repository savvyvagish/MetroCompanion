//
//  TrackingStatusView.swift
//  MetroCompanion
//

import SwiftUI

/// One row saying what automatic tracking knows, keeping three things apart:
/// the confirmed station (journey state), an estimate (location suggests, not
/// yet confirmed), and unknown (no usable signal).
struct TrackingStatusView: View {
    let journey: JourneyProgress

    @Environment(JourneyController.self) private var journeys

    var body: some View {
        // Re-read the clock periodically so "no signal for N min" stays current. Display only.
        TimelineView(.periodic(from: .now, by: 15)) { context in
            let content = content(at: context.date)
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: content.symbol)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(content.tint)
                    .frame(width: 24)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(content.title)
                        .font(.subheadline.weight(.semibold))
                    Text(content.detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if content.showsSettings {
                        Button("Open Settings") { openSettings() }
                            .font(.footnote.weight(.semibold))
                            .padding(.top, 2)
                    }
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            .task(id: context.date) { await journeys.refreshTrackingStatus() }
        }
        .animation(.default, value: journeys.tracking)
    }

    private struct Content {
        var symbol: String
        var tint: Color
        var title: String
        var detail: String
        var showsSettings = false
    }

    private var confirmedName: String { journey.currentStop.station.name }

    private func content(at now: Date) -> Content {
        switch journeys.tracking {
        case .off:
            return Content(symbol: "location.slash", tint: .secondary, title: "Automatic tracking off", detail: "Confirm stations manually.")
        case .requestingPermission:
            return Content(symbol: "location", tint: .secondary, title: "Waiting for location permission", detail: "Choose “Allow While Using App”.")
        case .denied:
            return Content(symbol: "location.slash", tint: .orange, title: "Location access is off",
                           detail: "Allow it in Settings to track automatically. Manual confirmation still works.", showsSettings: true)
        case .restricted:
            return Content(symbol: "lock", tint: .orange, title: "Location is restricted on this iPhone",
                           detail: "Device settings prevent location access. Confirm stations manually.")
        case .reducedAccuracy:
            return Content(symbol: "location.circle", tint: .orange, title: "Precise Location is off",
                           detail: "Approximate location can't tell stations apart. Turn on Precise Location for MetroCompanion in Settings.", showsSettings: true)
        case .unavailable:
            return Content(symbol: "location.slash", tint: .secondary, title: "Location isn't available", detail: "Confirm stations manually.")
        case .active(let estimate, let background):
            let scope = background ? "Tracking, including when locked." : "Tracking while the app is open."
            switch estimate {
            case .waitingForFix:
                return Content(symbol: "location", tint: .secondary, title: "Looking for your location",
                               detail: "Confirmed: \(confirmedName). \(scope)")
            case .atConfirmedStop:
                return Content(symbol: "location.fill", tint: .green, title: "Confirmed at \(confirmedName)",
                               detail: scope)
            case .leftConfirmedStop:
                return Content(symbol: "location.fill", tint: .green, title: "Left \(confirmedName)",
                               detail: "Estimated from your location. Next to confirm: \(journey.nextStop?.station.name ?? "—"). \(scope)")
            case .approaching(let stopIndex, let observations, let required):
                let name = journey.route.stops[stopIndex].station.name
                let skipping = stopIndex - journey.currentStopIndex - 1
                let skipNote = skipping > 0 ? " Skipping \(skipping) undetected \(skipping == 1 ? "stop" : "stops") needs extra checks." : ""
                return Content(symbol: "location.fill.viewfinder", tint: .blue, title: "Probably at \(name)",
                               detail: "Estimate, \(observations) of \(required) location checks. Confirmed: \(confirmedName).\(skipNote)")
            case .signalLost(let since):
                let minutes = max(1, Int(now.timeIntervalSince(since) / 60))
                return Content(symbol: "location.slash.fill", tint: .orange, title: "No GPS signal for \(minutes) min",
                               detail: "Common underground. Progress is unknown since \(confirmedName), the last confirmed station. Tracking resumes when the signal returns, or confirm manually.")
            }
        }
    }

    private func openSettings() {
        #if os(iOS)
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
        #endif
    }
}
