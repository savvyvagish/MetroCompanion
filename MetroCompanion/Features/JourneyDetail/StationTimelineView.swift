//
//  StationTimelineView.swift
//  MetroCompanion
//

import SwiftUI

/// Ordered station list with a line-coloured rail. When `currentIndex` is set,
/// passed stations are dimmed and the current one is highlighted.
struct StationTimelineView: View {
    let route: Route
    var currentIndex: Int?
    /// Called when a row is tapped; rows are plain text when this is `nil`.
    var onTap: ((RouteStop) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(route.stops) { stop in
                let row = StationTimelineRow(
                    stop: stop,
                    incomingLine: stop.index > 0 ? route.stops[stop.index - 1].line : nil,
                    isLast: stop.index == route.stops.count - 1,
                    state: state(for: stop)
                )
                if let onTap, let currentIndex, stop.index > currentIndex {
                    Button { onTap(stop) } label: { row.contentShape(Rectangle()) }
                        .buttonStyle(.plain)
                        .accessibilityHint("Marks this stop as reached")
                } else {
                    row
                }
            }
        }
    }

    private func state(for stop: RouteStop) -> StationTimelineRow.ProgressState {
        guard let currentIndex else { return .upcoming }
        if stop.index < currentIndex { return .passed }
        if stop.index == currentIndex { return .current }
        return .upcoming
    }
}

struct StationTimelineRow: View {
    enum ProgressState: Equatable { case passed, current, upcoming }

    let stop: RouteStop
    let incomingLine: MetroLine?
    let isLast: Bool
    let state: ProgressState

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var majorNode: CGFloat = 14
    @ScaledMetric(relativeTo: .body) private var minorNode: CGFloat = 9
    @ScaledMetric(relativeTo: .body) private var railWidth: CGFloat = 4

    private var isMajor: Bool { stop.role != .intermediate }
    private var columnWidth: CGFloat { majorNode + 10 }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            rail
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(stop.station.name)
                        .font(isMajor || state == .current ? .body.weight(.semibold) : .subheadline)
                        .foregroundStyle(state == .passed ? .secondary : .primary)
                    if let subtitle {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                if state == .current {
                    Text("Now")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .transition(.opacity)
                }
            }
            .padding(.vertical, isMajor || state == .current ? 9 : 6)
        }
        .animation(.journeyUpdate(reduceMotion: reduceMotion), value: state)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var subtitle: String? {
        switch stop.role {
        case .origin: stop.line.isWalking ? "Start" : "Start · \(stop.line.name)"
        case .destination: "Destination"
        case .interchange where stop.line.isWalking: "Walk to the next station · transfer inferred from location"
        case .interchange: "Change to \(stop.line.name)"
        case .intermediate: nil
        }
    }

    private var rail: some View {
        VStack(spacing: 0) {
            segment(incomingLine, height: isMajor || state == .current ? 12 : 9)
            node
            segment(isLast ? nil : stop.line, height: nil)
        }
        .frame(width: columnWidth)
    }

    /// A line-coloured rail piece; dotted for walking, empty at the ends.
    @ViewBuilder
    private func segment(_ line: MetroLine?, height: CGFloat?) -> some View {
        Group {
            if let line, line.isWalking {
                GeometryReader { proxy in
                    Path { path in
                        path.move(to: CGPoint(x: proxy.size.width / 2, y: 2))
                        path.addLine(to: CGPoint(x: proxy.size.width / 2, y: proxy.size.height))
                    }
                    .stroke(.tertiary, style: StrokeStyle(lineWidth: railWidth - 1, lineCap: .round, dash: [0.1, railWidth + 2]))
                }
            } else {
                Rectangle()
                    .fill(line?.color ?? .clear)
                    .frame(width: railWidth)
            }
        }
        .frame(height: height)
        .frame(maxHeight: height == nil ? .infinity : nil)
    }

    @ViewBuilder
    private var node: some View {
        if state == .current {
            // Same ringed knob as the progress rail, with a soft halo.
            Circle()
                .fill(.white)
                .overlay(Circle().strokeBorder(stop.line.isWalking ? Color.secondary : stop.line.color, lineWidth: 4))
                .frame(width: majorNode + 2, height: majorNode + 2)
                .background(Circle().fill(stop.line.color.opacity(0.22)).frame(width: majorNode + 10, height: majorNode + 10))
                .transition(.scale(scale: 0.6).combined(with: .opacity))
        } else if stop.role == .interchange, let arriving = stop.arrivingLine {
            Circle()
                .strokeBorder(stop.line.isWalking ? arriving.color : stop.line.color, lineWidth: 3)
                .background(Circle().fill(Color.cardBackground))
                .overlay(Circle().fill(arriving.color).padding(5))
                .frame(width: majorNode + 2, height: majorNode + 2)
        } else if isMajor {
            Circle()
                .strokeBorder(stop.line.color, lineWidth: 4)
                .background(Circle().fill(Color.cardBackground))
                .frame(width: majorNode, height: majorNode)
        } else {
            Circle()
                .fill(Color.cardBackground)
                .overlay(Circle().strokeBorder(stop.line.color, lineWidth: 2.5))
                .frame(width: minorNode, height: minorNode)
        }
    }

    private var accessibilityText: String {
        var parts = [stop.station.name]
        if let subtitle { parts.append(subtitle) }
        switch state {
        case .passed: parts.append("passed")
        case .current: parts.append("current station")
        case .upcoming: break
        }
        return parts.joined(separator: ", ")
    }
}
