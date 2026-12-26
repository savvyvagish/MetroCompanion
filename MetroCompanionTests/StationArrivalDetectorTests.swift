//
//  StationArrivalDetectorTests.swift
//  MetroCompanionTests
//
//  Location processing driven entirely by simulated samples.
//

import Foundation
import Testing
@testable import MetroCompanion

@MainActor
struct StationArrivalDetectorTests {
    /// 0.009° latitude ≈ 1000 m. a…e are 1 km apart heading north.
    /// p and q share coordinates (like Bhikaji Cama Place / Sarojini Nagar); s1–s2 are 250 m apart.
    static let coordinates: [Station.ID: (latitude: Double, longitude: Double)] = [
        "a": (28.600, 77.200), "b": (28.609, 77.200), "c": (28.618, 77.200), "d": (28.627, 77.200), "e": (28.636, 77.200),
        "p": (28.700, 77.300), "q": (28.700, 77.300), "r": (28.709, 77.300),
        "s1": (28.800, 77.400), "s2": (28.80225, 77.400), "s3": (28.811, 77.400),
    ]

    let detector = StationArrivalDetector(coordinates: Self.coordinates)
    let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    private func journey(_ ids: [Station.ID]) -> JourneyProgress {
        let line = MetroLine(id: "l", name: "Test Line", shortName: "Test", colorHex: "#000000")
        let stations = ids.map { Station(id: $0, name: $0.uppercased(), lineIDs: ["l"]) }
        return JourneyProgress(route: try! Route(legs: [RouteLeg(line: line, stations: stations)]), isDemo: false, trackingMode: .location)
    }

    private func at(_ id: Station.ID, north meters: Double = 0, accuracy: Double = 30, _ seconds: TimeInterval) -> LocationSample {
        let c = Self.coordinates[id]!
        return LocationSample(latitude: c.latitude + meters / 111_000, longitude: c.longitude, accuracy: accuracy, timestamp: t0.addingTimeInterval(seconds))
    }

    /// Assesses a sample as if it arrived when it was taken (or at `now`).
    private func feed(_ sample: LocationSample, _ j: JourneyProgress, _ status: inout StationArrivalDetector.Status, now: TimeInterval? = nil) -> StationArrivalDetector.Assessment {
        detector.assess(sample, journey: j, status: &status, now: now.map { t0.addingTimeInterval($0) } ?? sample.timestamp)
    }

    // MARK: Station matching and observations

    @Test func singleFixNeverConfirms() {
        let j = journey(["a", "b", "c"])
        var s = StationArrivalDetector.Status()
        do { let r = feed(at("a", north: 400, 0), j, &s); #expect(r == .notYet) } // left A
        do { let r = feed(at("b", 60), j, &s); #expect(r == .observing(stopIndex: 1, observations: 1, required: 2)) }
        do { let r = feed(at("b", north: 20, 65), j, &s); #expect(r == .reached(stopIndex: 1, skippedStops: 0)) }
    }

    @Test func mustLeaveConfirmedStationFirst() {
        let j = journey(["a", "b", "c"])
        var s = StationArrivalDetector.Status()
        // Lingering 300 m from A (inside its departure radius): B is 700 m away, nothing happens.
        do { let r = feed(at("a", north: 300, 0), j, &s); #expect(r == .notYet) }
        #expect(!s.hasDepartedCurrentStop)
        // Leaving, then walking back into A, resets the departure.
        _ = feed(at("a", north: 400, 10), j, &s)
        #expect(s.hasDepartedCurrentStop)
        _ = feed(at("a", 20), j, &s)
        #expect(!s.hasDepartedCurrentStop)
        #expect(s.departedAt == nil)
    }

    @Test func onlyLaterRouteStationsAreCandidates() {
        var j = journey(["a", "b", "c"])
        var s = StationArrivalDetector.Status()
        _ = feed(at("a", north: 400, 0), j, &s)
        _ = feed(at("b", 60), j, &s)
        _ = feed(at("b", 65), j, &s)
        j.confirmArrival(atStopIndex: 1)
        detector.resetForNewStop(&s)
        // A is behind: being there never counts.
        do { let r = feed(at("a", 200), j, &s); #expect(r == .notYet) }
        // A spot near no route station.
        let offRoute = LocationSample(latitude: 28.5, longitude: 77.0, accuracy: 20, timestamp: t0.addingTimeInterval(210))
        do { let r = feed(offRoute, j, &s); #expect(r == .notYet) }
        // Station P belongs to a different route and is ignored even with a perfect fix.
        do { let r = feed(at("p", 220), j, &s); #expect(r == .notYet) }
    }

    // MARK: Accuracy and freshness

    @Test func accuracyThresholds() {
        let j = journey(["a", "b", "c"])
        var s = StationArrivalDetector.Status()
        _ = feed(at("a", north: 400, 0), j, &s)
        do { let r = feed(at("b", accuracy: 150, 60), j, &s); #expect(r == .ignoredInaccurate) }
        do { let r = feed(at("b", accuracy: -1, 61), j, &s); #expect(r == .ignoredInaccurate) }
        #expect(s.candidate == nil) // inaccurate fixes add no evidence
        do { let r = feed(at("b", accuracy: 90, 62), j, &s); #expect(r == .observing(stopIndex: 1, observations: 1, required: 2)) }
    }

    @Test func staleAndOutOfOrderFixesAreIgnored() {
        let j = journey(["a", "b", "c"])
        var s = StationArrivalDetector.Status()
        // A cached fix delivered 60 s late.
        do { let r = feed(at("b", 0), j, &s, now: 60); #expect(r == .ignoredStale) }
        _ = feed(at("a", north: 400, 100), j, &s)
        // Older than the last accepted fix.
        do { let r = feed(at("b", 90), j, &s, now: 101); #expect(r == .ignoredStale) }
    }

    // MARK: Duplicate suppression

    @Test func noRepeatConfirmationAndMinimumInterval() {
        var j = journey(["a", "b", "c"])
        var s = StationArrivalDetector.Status()
        _ = feed(at("a", north: 400, 0), j, &s)
        _ = feed(at("b", 60), j, &s)
        do { let r = feed(at("b", 65), j, &s); #expect(r == .reached(stopIndex: 1, skippedStops: 0)) }
        j.confirmArrival(atStopIndex: 1)
        // More fixes at B: it's now the confirmed station, never a candidate again.
        do { let r = feed(at("b", 70), j, &s); #expect(r == .notYet) }
        do { let r = feed(at("b", north: 30, 75), j, &s); #expect(r == .notYet) }
        // Leaving B and reaching C within 30 s of B's confirmation is suppressed…
        _ = feed(at("b", north: 400, 78), j, &s)
        do { let r = feed(at("c", 85), j, &s); #expect(r == .notYet) }
        do { let r = feed(at("c", 90), j, &s); #expect(r == .notYet) }
        // …and counts again afterwards.
        do { let r = feed(at("c", 96), j, &s); #expect(r == .observing(stopIndex: 2, observations: 1, required: 2)) }
        do { let r = feed(at("c", 100), j, &s); #expect(r == .reached(stopIndex: 2, skippedStops: 0)) }
    }

    @Test func evidenceExpires() {
        let j = journey(["a", "b", "c"])
        var s = StationArrivalDetector.Status()
        _ = feed(at("a", north: 400, 0), j, &s)
        _ = feed(at("b", 60), j, &s)
        // The next qualifying fix comes 200 s later (> 180 s lifetime): counting starts again.
        do { let r = feed(at("b", 260), j, &s); #expect(r == .observing(stopIndex: 1, observations: 1, required: 2)) }
    }

    // MARK: Skipping stations

    @Test func skippingNeedsStrongerEvidence() {
        let j = journey(["a", "b", "c", "d"])
        var s = StationArrivalDetector.Status()
        // Underground from A, emerging at C: B was never seen.
        do { let r = feed(at("c", 300), j, &s); #expect(r == .observing(stopIndex: 2, observations: 1, required: 3)) }
        do { let r = feed(at("c", 305), j, &s); #expect(r == .observing(stopIndex: 2, observations: 2, required: 3)) }
        do { let r = feed(at("c", 312), j, &s); #expect(r == .reached(stopIndex: 2, skippedStops: 1)) }
    }

    @Test func skipRejectsCoarseFixesAndBursts() {
        let j = journey(["a", "b", "c", "d"])
        var s = StationArrivalDetector.Status()
        // 80 m accuracy is fine for the next stop but not to skip one.
        do { let r = feed(at("c", accuracy: 80, 300), j, &s); #expect(r == .ignoredInaccurate) }
        // Three good fixes within 4 s: not spread out enough.
        _ = feed(at("c", 400), j, &s)
        _ = feed(at("c", 402), j, &s)
        do { let r = feed(at("c", 404), j, &s); #expect(r == .observing(stopIndex: 2, observations: 3, required: 3)) }
        do { let r = feed(at("c", 411), j, &s); #expect(r == .reached(stopIndex: 2, skippedStops: 1)) }
    }

    // MARK: Nearby stations

    @Test func identicalCoordinatesAreAmbiguousUntilALaterStation() {
        let j = journey(["p", "q", "r"])
        var s = StationArrivalDetector.Status()
        // Q has P's coordinates: no fix can tell them apart.
        do { let r = feed(at("q", 0), j, &s); #expect(r == .ambiguous(stopIndex: 1)) }
        do { let r = feed(at("q", 10), j, &s); #expect(r == .ambiguous(stopIndex: 1)) }
        #expect(s.candidate == nil)
        #expect(!detector.canDetect(hopFrom: "p", to: "q"))
        // Reaching R resolves it, with skip-level evidence.
        _ = feed(at("r", 300), j, &s)
        _ = feed(at("r", 305), j, &s)
        do { let r = feed(at("r", 311), j, &s); #expect(r == .reached(stopIndex: 2, skippedStops: 1)) }
    }

    @Test func stationsTooCloseToSeparateWaitForManualOrSkip() {
        let j = journey(["s1", "s2", "s3"])
        var s = StationArrivalDetector.Status()
        #expect(!detector.canDetect(hopFrom: "s1", to: "s2"))
        // At S2 (250 m from S1): still within S1's departure radius, so never confirmed.
        do { let r = feed(at("s2", 0), j, &s); #expect(r == .notYet) }
        do { let r = feed(at("s2", 10), j, &s); #expect(r == .notYet) }
    }

    // MARK: Walking is not riding

    @Test func walkingPaceIsRejected() {
        let j = journey(["a", "b", "c"])
        var s = StationArrivalDetector.Status()
        // Walking north from A with a fix every minute (continuous signal).
        _ = feed(at("a", north: 400, 0), j, &s)
        for t in stride(from: 60.0, through: 840, by: 60) {
            _ = feed(at("a", north: 400 + t * 0.45, t), j, &s)
        }
        _ = feed(at("b", 900), j, &s)
        // 1 km in 15 minutes ≈ 1.1 m/s.
        do { let r = feed(at("b", 905), j, &s); #expect(r == .tooSlow(stopIndex: 1)) }
    }

    @Test func paceIsNotJudgedAcrossSignalGaps() {
        let j = journey(["a", "b", "c"])
        var s = StationArrivalDetector.Status()
        // Left A, then nothing for 15 minutes (underground, or a long platform wait).
        _ = feed(at("a", north: 400, 0), j, &s)
        _ = feed(at("b", 900), j, &s)
        #expect(s.signalGapSinceDeparture)
        do { let r = feed(at("b", 905), j, &s); #expect(r == .reached(stopIndex: 1, skippedStops: 0)) }
    }

    // MARK: GPS loss and recovery

    @Test func signalLossKeepsLastConfirmedAndRecovers() {
        var j = journey(["a", "b", "c"])
        var s = StationArrivalDetector.Status()
        s.listeningSince = t0
        func estimate(_ seconds: TimeInterval) -> ProgressEstimate {
            detector.estimate(journey: j, status: s, now: t0.addingTimeInterval(seconds))
        }
        #expect(estimate(30) == .waitingForFix)
        #expect(estimate(120) == .signalLost(since: t0))

        _ = feed(at("a", 130), j, &s)
        #expect(estimate(131) == .atConfirmedStop)
        _ = feed(at("a", north: 400, 140), j, &s)
        #expect(estimate(141) == .leftConfirmedStop)

        // Underground: only junk fixes for 10 minutes.
        for t in stride(from: 150.0, to: 750, by: 30) {
            let r = feed(at("b", accuracy: 800, t), j, &s)
            #expect(r == .ignoredInaccurate)
        }
        #expect(estimate(750) == .signalLost(since: t0.addingTimeInterval(140)))
        #expect(j.currentStopIndex == 0) // nothing moved without evidence

        // Signal returns at B.
        do { let r = feed(at("b", 760), j, &s); #expect(r == .observing(stopIndex: 1, observations: 1, required: 2)) }
        #expect(estimate(761) == .approaching(stopIndex: 1, observations: 1, required: 2))
        do { let r = feed(at("b", 766), j, &s); #expect(r == .reached(stopIndex: 1, skippedStops: 0)) }
        j.confirmArrival(atStopIndex: 1)
        #expect(estimate(767) == .atConfirmedStop)
    }

    @Test func inactiveOnceJourneyIsOver() {
        var j = journey(["a", "b"])
        var s = StationArrivalDetector.Status()
        j.confirmArrival(atStopIndex: 1)
        do { let r = feed(at("b", 0), j, &s); #expect(r == .inactive) }
    }

    // MARK: Real network

    @Test func realNetworkUndetectableHops() {
        let data = GTFSFixture.data
        let detector = StationArrivalDetector(coordinates: data.coordinates)
        func id(_ name: String) -> Station.ID { GTFSFixture.stationID(named: name) }
        #expect(!detector.canDetect(hopFrom: id("Bhikaji Cama Place"), to: id("Sarojini Nagar")))
        #expect(!detector.canDetect(hopFrom: id("Sikanderpur"), to: id("Sikanderpur (Rapid Metro)")))
        #expect(detector.canDetect(hopFrom: id("Karol Bagh"), to: id("Rajendra Place"))) // 374 m
        #expect(detector.canDetect(hopFrom: id("Rajiv Chowk"), to: id("Patel Chowk")))
        var undetectable = 0, total = 0
        for sequence in data.network.sequences {
            for (a, b) in zip(sequence.stationIDs, sequence.stationIDs.dropFirst()) {
                total += 1
                if !detector.canDetect(hopFrom: a, to: b) { undetectable += 1 }
            }
        }
        #expect(total == 794)
        #expect(undetectable == 4, "undetectable hops: \(undetectable)")
    }

    @Test func realRouteWithDuplicateCoordinatesIsAmbiguous() throws {
        // Pink Line: Bhikaji Cama Place and Sarojini Nagar share coordinates in stops.txt.
        let data = GTFSFixture.data
        let route = try GraphRoutePlanner().route(from: GTFSFixture.stationID(named: "Bhikaji Cama Place"),
                                                  to: GTFSFixture.stationID(named: "Dilli Haat - INA"), in: data.network)
        let detector = StationArrivalDetector(coordinates: data.coordinates)
        let j = JourneyProgress(route: route, isDemo: false, trackingMode: .location)
        var s = StationArrivalDetector.Status()
        let next = route.stops[1].station
        let c = try #require(data.coordinates[next.id])
        let sample = LocationSample(latitude: c.latitude, longitude: c.longitude, accuracy: 20, timestamp: t0)
        #expect(next.name == "Sarojini Nagar")
        let r = detector.assess(sample, journey: j, status: &s, now: t0)
        #expect(r == .ambiguous(stopIndex: 1))
    }
}
