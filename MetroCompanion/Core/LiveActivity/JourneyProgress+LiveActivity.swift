//
//  JourneyProgress+LiveActivity.swift
//  MetroCompanion
//

import Foundation

extension JourneyProgress {
    var activityAttributes: MetroJourneyAttributes {
        MetroJourneyAttributes(
            journeyID: id.uuidString,
            originName: route.origin.name,
            destinationName: route.destination.name,
            isDemo: isDemo
        )
    }

    /// Content for manual progress (no tracking indicator).
    var activityState: MetroJourneyAttributes.ContentState { activityState(tracking: nil) }

    /// Content for the Live Activity. `now` only decides whether the plan looks out of date;
    /// durations come from the plan's segments since the last confirmed checkpoint.
    func activityState(tracking: LiveTrackingIndicator?, now: Date = .now) -> MetroJourneyAttributes.ContentState {
        MetroJourneyAttributes.ContentState(
            currentStationName: currentStop.station.name,
            nextStationName: nextStop?.station.name,
            remainingStops: remainingStops,
            lineName: currentLine.name,
            lineShortName: currentLine.shortName,
            lineColorHex: currentLine.colorHex,
            progress: fractionComplete,
            interchangeHint: interchangeHint,
            hasArrived: hasArrived,
            changeAtCurrentStation: upcomingInterchange?.index == currentStopIndex,
            currentStopIndex: currentStopIndex,
            nextStopIsInterchange: nextStop?.role == .interchange,
            tracking: isOver ? nil : tracking,
            eta: isOver ? nil : etaContent(now: now)
        )
    }

    /// When the Live Activity should look stale: shortly after the next milestone's expected time.
    var activityStaleDate: Date? {
        timing.flatMap { JourneyTimingSnapshot.staleDate(plan: $0, journey: self) }
    }

    /// The remaining-journey estimate, built once for both the app and the Live Activity.
    func etaContent(now: Date) -> JourneyETAContent? {
        guard let plan = timing, let snapshot = timingSnapshot(at: now),
              let toDestination = snapshot.secondsToDestination else { return nil }
        let change = snapshot.next.flatMap { next -> JourneyETAContent.Change? in
            guard next.isChange, let lineName = next.toLineName else { return nil }
            return JourneyETAContent.Change(
                stationName: next.stationName, stopIndex: next.stopIndex, toLineName: lineName,
                toLineShortName: next.toLineShortName ?? lineName, toLineColorHex: next.toLineColorHex ?? "#8E8E93",
                isWalk: next.kind == .walk, isSameLine: next.kind == .trainChange,
                walkToStationName: next.walkToStationName,
                secondsFromCheckpoint: snapshot.secondsToNext ?? next.secondsFromCheckpoint)
        }
        return JourneyETAContent(
            basisLabel: plan.basisLabel,
            isApproximate: plan.basis == .typicalRunTimes,
            excludesWaiting: plan.excludesWaiting,
            checkpointName: route.stops[plan.fromStopIndex].station.name,
            secondsToDestination: toDestination,
            nextChange: change,
            laterChanges: snapshot.laterChanges.count,
            mayBeOutOfDate: snapshot.needsRecalculation
        )
    }

    /// Short instruction about the next line change, if one is ahead.
    var interchangeHint: String? {
        guard let interchange = upcomingInterchange else { return nil }
        if interchange.line.isWalking, interchange.index + 1 < route.stops.count {
            let walkTo = route.stops[interchange.index + 1].station.name
            return interchange.index == currentStopIndex
                ? "Walk to \(walkTo)"
                : "Walk from \(interchange.station.name) to \(walkTo)"
        }
        if interchange.index == currentStopIndex {
            return "Change here for \(interchange.line.name)"
        }
        return "Change at \(interchange.station.name) for \(interchange.line.name)"
    }
}
