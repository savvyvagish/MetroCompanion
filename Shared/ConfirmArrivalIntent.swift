//
//  ConfirmArrivalIntent.swift
//  Shared between MetroCompanion and MetroCompanionWidgetExtension.
//

import Foundation
#if os(iOS)
import AppIntents
#endif

/// Lets the app handle intents triggered from the Live Activity. The widget
/// extension compiles the intent so it can render the button, but iOS runs
/// `LiveActivityIntent.perform()` in the app's process, where this is set.
@MainActor
enum JourneyIntentBridge {
    /// Called with the journey ID and the stop index the rider says they've reached
    /// (`nil` when the Live Activity content predates that field: treat as "the next stop").
    static var confirmArrivalHandler: ((_ journeyID: String, _ stopIndex: Int?) async -> Void)?
}

#if os(iOS)
/// The manual fallback on the Live Activity: "I've reached the next station".
/// It never fires on its own; the rider has to tap it.
struct ConfirmArrivalIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Reached Next Station"
    static let description = IntentDescription("Confirms you've reached the next station on your metro journey.")
    static let isDiscoverable = false

    @Parameter(title: "Journey ID")
    var journeyID: String

    /// The stop being confirmed. A stale tap (e.g. a double tap) carries an index
    /// the journey has already passed and is ignored.
    @Parameter(title: "Stop Index")
    var stopIndex: Int?

    init() {}

    init(journeyID: String, stopIndex: Int?) {
        self.journeyID = journeyID
        self.stopIndex = stopIndex
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        await JourneyIntentBridge.confirmArrivalHandler?(journeyID, stopIndex)
        return .result()
    }
}
#endif
