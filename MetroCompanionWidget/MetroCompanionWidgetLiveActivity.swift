//
//  MetroCompanionWidgetLiveActivity.swift
//  MetroCompanionWidget
//
//  Created by Vagish Shandilya on 24/10/26.
//

import ActivityKit
import WidgetKit
import SwiftUI

struct MetroCompanionWidgetLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: MetroJourneyAttributes.self) { context in
            Group {
                if let eta = context.state.eta {
                    TimingLockScreenView(attributes: context.attributes, state: context.state, eta: eta, isStale: context.isStale)
                } else {
                    // No ETA possible: fall back to the station-by-station layout.
                    JourneyLockScreenView(attributes: context.attributes, state: context.state)
                }
            }
            .activitySystemActionForegroundColor(.primary)
        } dynamicIsland: { context in
            let state = context.state
            let attributes = context.attributes
            let isStale = context.isStale
            // The center region stays empty: text squeezed between the leading and
            // trailing regions truncates, so primary content lives in the full-width bottom.
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    IslandLineLabel(state: state)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if let eta = state.eta {
                        IslandArrivalLabel(eta: eta)
                    } else {
                        IslandRemainingLabel(state: state)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if let eta = state.eta {
                        IslandTimingBottom(attributes: attributes, state: state, eta: eta, isStale: isStale)
                    } else {
                        IslandExpandedBottom(attributes: attributes, state: state)
                    }
                }
            } compactLeading: {
                CompactLineGlyph(state: state)
            } compactTrailing: {
                if let eta = state.eta {
                    CompactTiming(state: state, eta: eta, isStale: isStale)
                } else {
                    CompactRemaining(state: state)
                }
            } minimal: {
                if let eta = state.eta {
                    MinimalTiming(state: state, eta: eta, isStale: isStale)
                } else {
                    MinimalProgress(state: state)
                }
            }
            .keylineTint(state.islandLineColor)
        }
    }
}

// MARK: - Previews

extension MetroJourneyAttributes {
    fileprivate static let preview = MetroJourneyAttributes(
        journeyID: "preview",
        originName: "Hauz Khas",
        destinationName: "Karol Bagh",
        isDemo: true
    )
}

extension JourneyETAContent {
    fileprivate static let changeAhead = JourneyETAContent(
        basisLabel: "Scheduled", isApproximate: false, excludesWaiting: false, checkpointName: "Hauz Khas",
        secondsToDestination: 31 * 60,
        nextChange: .init(stationName: "Rajiv Chowk", stopIndex: 9, toLineName: "Blue Line", toLineShortName: "Blue",
                          toLineColorHex: "#1E63B5", isWalk: false, isSameLine: false, walkToStationName: nil,
                          secondsFromCheckpoint: 13 * 60),
        laterChanges: 0, mayBeOutOfDate: false)
    fileprivate static let destinationOnly = JourneyETAContent(
        basisLabel: "Approximate", isApproximate: true, excludesWaiting: true, checkpointName: "Rajiv Chowk",
        secondsToDestination: 9 * 60, nextChange: nil, laterChanges: 0, mayBeOutOfDate: false)
}

extension MetroJourneyAttributes.ContentState {
    fileprivate static var timedChange: Self { var s = enRoute; s.eta = .changeAhead; return s }
    fileprivate static var timedDestination: Self { var s = changingHere; s.eta = .destinationOnly; return s }

    fileprivate static let enRoute = Self(
        currentStationName: "Green Park",
        nextStationName: "AIIMS",
        remainingStops: 11,
        lineName: "Yellow Line",
        lineShortName: "Yellow",
        lineColorHex: "#F2C200",
        progress: 1.0 / 12.0,
        interchangeHint: "Change at Rajiv Chowk for Blue Line",
        hasArrived: false
    )

    fileprivate static let changingHere = Self(
        currentStationName: "Rajiv Chowk",
        nextStationName: "R K Ashram Marg",
        remainingStops: 3,
        lineName: "Blue Line",
        lineShortName: "Blue",
        lineColorHex: "#1E63B5",
        progress: 9.0 / 12.0,
        interchangeHint: "Change here for Blue Line",
        hasArrived: false,
        changeAtCurrentStation: true
    )

    fileprivate static let longName = Self(
        currentStationName: "Brigadier Hoshiyar Singh",
        nextStationName: "Bahadurgarh City",
        remainingStops: 27,
        lineName: "Orange/Airport Line",
        lineShortName: "Orange/Airport",
        lineColorHex: "#E8731A",
        progress: 0.12,
        interchangeHint: nil,
        hasArrived: false
    )

    fileprivate static let arrived = Self(
        currentStationName: "Karol Bagh",
        nextStationName: nil,
        remainingStops: 0,
        lineName: "Blue Line",
        lineShortName: "Blue",
        lineColorHex: "#1E63B5",
        progress: 1,
        interchangeHint: nil,
        hasArrived: true
    )
}

#Preview("Lock Screen", as: .content, using: MetroJourneyAttributes.preview) {
    MetroCompanionWidgetLiveActivity()
} contentStates: {
    MetroJourneyAttributes.ContentState.timedChange
    MetroJourneyAttributes.ContentState.timedDestination
    MetroJourneyAttributes.ContentState.enRoute
    MetroJourneyAttributes.ContentState.changingHere
    MetroJourneyAttributes.ContentState.longName
    MetroJourneyAttributes.ContentState.arrived
}

#Preview("Expanded", as: .dynamicIsland(.expanded), using: MetroJourneyAttributes.preview) {
    MetroCompanionWidgetLiveActivity()
} contentStates: {
    MetroJourneyAttributes.ContentState.timedChange
    MetroJourneyAttributes.ContentState.timedDestination
    MetroJourneyAttributes.ContentState.enRoute
    MetroJourneyAttributes.ContentState.changingHere
    MetroJourneyAttributes.ContentState.longName
    MetroJourneyAttributes.ContentState.arrived
}

#Preview("Compact", as: .dynamicIsland(.compact), using: MetroJourneyAttributes.preview) {
    MetroCompanionWidgetLiveActivity()
} contentStates: {
    MetroJourneyAttributes.ContentState.enRoute
}

#Preview("Minimal", as: .dynamicIsland(.minimal), using: MetroJourneyAttributes.preview) {
    MetroCompanionWidgetLiveActivity()
} contentStates: {
    MetroJourneyAttributes.ContentState.enRoute
}
