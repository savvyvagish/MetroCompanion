//
//  JourneyStore.swift
//  MetroCompanion
//

import Foundation

/// Persists the active journey so it survives app relaunch and can be
/// reconciled with any Live Activity that is still running.
nonisolated protocol JourneyStore: Sendable {
    func load() -> JourneyProgress?
    func save(_ journey: JourneyProgress)
    func clear()
}

nonisolated struct UserDefaultsJourneyStore: JourneyStore, @unchecked Sendable {
    private let defaults: UserDefaults
    private let key: String

    init(defaults: UserDefaults = .standard, key: String = "activeJourney.v2") {
        self.defaults = defaults
        self.key = key
    }

    func load() -> JourneyProgress? {
        guard let data = defaults.data(forKey: key) else { return nil }
        guard let journey = try? JSONDecoder().decode(JourneyProgress.self, from: data) else {
            // Unreadable (e.g. schema change): drop it rather than crash or show garbage.
            defaults.removeObject(forKey: key)
            return nil
        }
        return journey
    }

    func save(_ journey: JourneyProgress) {
        guard let data = try? JSONEncoder().encode(journey) else { return }
        defaults.set(data, forKey: key)
    }

    func clear() {
        defaults.removeObject(forKey: key)
    }
}

final nonisolated class InMemoryJourneyStore: JourneyStore, @unchecked Sendable {
    private var journey: JourneyProgress?

    init(_ journey: JourneyProgress? = nil) { self.journey = journey }

    func load() -> JourneyProgress? { journey }
    func save(_ journey: JourneyProgress) { self.journey = journey }
    func clear() { journey = nil }
}
