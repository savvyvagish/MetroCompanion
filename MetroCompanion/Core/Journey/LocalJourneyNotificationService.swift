//
//  LocalJourneyNotificationService.swift
//  MetroCompanion
//

import Foundation
import UserNotifications

/// Local notifications through UserNotifications. Nothing is scheduled on a
/// timer: a notification is posted only when the journey's state changes.
final class LocalJourneyNotificationService: JourneyNotificationService {
    private let center = UNUserNotificationCenter.current()

    func requestAuthorization() async -> Bool {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return true
        case .denied:
            return false
        case .notDetermined:
            return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        @unknown default:
            return false
        }
    }

    func notify(identifier: String, title: String, body: String) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        // Same identifier → replaces any pending/delivered copy instead of duplicating it.
        try? await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
    }

    func cancelAll(journeyID: String) async {
        let pending = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(journeyID) }
        center.removePendingNotificationRequests(withIdentifiers: pending)
        let delivered = await center.deliveredNotifications().map(\.request.identifier).filter { $0.hasPrefix(journeyID) }
        center.removeDeliveredNotifications(withIdentifiers: delivered)
    }
}
