//
//  Notifications.swift
//  LucasInTheWind
//

import Foundation
import UserNotifications
import os

private let log = Logger(subsystem: "Max-Leclercq.LucasInTheWind", category: "notifications")

/// A kite window at a favourite spot that may deserve a notification.
struct WindowAlert: Sendable, Equatable {
    let spotID: String
    let spotName: String
    let summary: WindowSummary

    var key: String { NotificationPlanner.key(spotID: spotID, window: summary.window) }
}

/// Which windows to announce (01 §Glanceables: new windows ≥ N h at a favourite, deduplicated per window).
enum NotificationPlanner {
    /// Minimum window length to notify (Settings will make this adjustable per favourite).
    static let defaultMinimumHours = 3

    /// Dedupe key: one notification per spot and window start.
    static func key(spotID: String, window: KiteWindow) -> String {
        "\(spotID)|\(Int(window.start.timeIntervalSince1970))"
    }

    /// Windows long enough that haven't been announced yet, one per key.
    static func newAlerts(_ candidates: [WindowAlert], alreadyNotified: Set<String>, minimumHours: Int) -> [WindowAlert] {
        var seen = alreadyNotified
        return candidates.filter { alert in
            alert.summary.window.hours >= minimumHours && seen.insert(alert.key).inserted
        }
    }

    static func content(for alert: WindowAlert, timeZone: TimeZone, units: SpeedUnit = .kmh) -> (title: String, body: String) {
        ("Kite window at \(alert.spotName)",
         "\(GlanceText.windowLine(alert.summary, timeZone: timeZone, units: units)) (\(alert.summary.source), "
            + "\(alert.summary.window.hours) h). Modelled wind: check conditions on site.")
    }
}

/// Posts local notifications and remembers what was announced (`notified-windows.json`).
@MainActor
final class WindowNotifier {
    /// Announced keys → the window's end, so old entries can be dropped.
    private let file: JSONFile<[String: Date]>

    init(directory: URL) {
        file = JSONFile(url: directory.appending(path: "notified-windows.json"))
    }

    var notifiedKeys: Set<String> { Set((file.load() ?? [:]).keys) }

    func requestAuthorizationIfNeeded() async {
        let center = UNUserNotificationCenter.current()
        guard await center.notificationSettings().authorizationStatus == .notDetermined else { return }
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
    }

    /// Posts the alerts that are new and records them; returns what was posted.
    @discardableResult
    func deliver(_ candidates: [WindowAlert], now: Date, timeZone: TimeZone,
                 minimumHours: Int = NotificationPlanner.defaultMinimumHours, units: SpeedUnit = .kmh) async -> [WindowAlert] {
        var notified = (file.load() ?? [:]).filter { $0.value > now }  // forget windows that are over
        let alerts = NotificationPlanner.newAlerts(candidates, alreadyNotified: Set(notified.keys), minimumHours: minimumHours)
        let center = UNUserNotificationCenter.current()
        for alert in alerts {
            let content = UNMutableNotificationContent()
            let text = NotificationPlanner.content(for: alert, timeZone: timeZone, units: units)
            content.title = text.title
            content.body = text.body
            content.sound = .default
            do {
                try await center.add(UNNotificationRequest(identifier: alert.key, content: content, trigger: nil))
            } catch {
                log.error("Notification failed: \(error.localizedDescription, privacy: .public)")
            }
            notified[alert.key] = alert.summary.window.end.addingTimeInterval(3600)
        }
        try? file.save(notified)
        return alerts
    }
}
