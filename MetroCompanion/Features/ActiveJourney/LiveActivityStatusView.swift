//
//  LiveActivityStatusView.swift
//  MetroCompanion
//

import SwiftUI

/// One quiet row saying whether the Lock Screen / Dynamic Island activity is
/// showing, with an explanation and a fix only when it isn't.
struct LiveActivityStatusView: View {
    let status: LiveActivityStatus
    let onRestart: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                if let detail {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            if canRestart {
                Button("Show", action: onRestart)
                    .buttonStyle(.glass)
                    .controlSize(.small)
                    .accessibilityLabel("Show Live Activity")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .contain)
        .animation(.default, value: status)
    }

    private var canRestart: Bool {
        switch status {
        case .notRunning, .failed: true
        default: false
        }
    }

    private var symbol: String {
        switch status {
        case .running: "platter.filled.top.iphone"
        case .completed: "checkmark.circle"
        case .idle, .notRunning: "platter.top.iphone"
        case .disabled, .unsupported: "nosign"
        case .failed: "exclamationmark.triangle.fill"
        }
    }

    private var tint: Color {
        switch status {
        case .running, .completed: .green
        case .failed: .orange
        default: .secondary
        }
    }

    private var title: String {
        switch status {
        case .running: "On Lock Screen and Dynamic Island"
        case .completed: "Journey complete"
        case .idle: "Live Activity off"
        case .notRunning: "Live Activity dismissed"
        case .disabled: "Live Activities are off"
        case .unsupported: "Live Activities unavailable"
        case .failed: "Live Activity couldn't start"
        }
    }

    private var detail: String? {
        switch status {
        case .running, .idle: nil
        case .completed: "The Live Activity stays on the Lock Screen for a while, then clears."
        case .notRunning: "Your journey continues here."
        case .disabled: "Turn them on in Settings › MetroCompanion › Live Activities. The journey still works here."
        case .unsupported: "This device doesn't support Live Activities."
        case .failed(let message): message
        }
    }
}
