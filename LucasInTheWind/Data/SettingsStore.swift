//
//  SettingsStore.swift
//  LucasInTheWind
//
//  User settings (01 §5), persisted to `settings.json`. Values are stored in m/s and degrees;
//  units only change what's displayed (03 §10).
//

import Foundation
import Observation

enum SpeedUnit: String, Codable, CaseIterable, Sendable, Identifiable {
    case kmh, ms, knots

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .kmh: "km/h"
        case .ms: "m/s"
        case .knots: "kn"
        }
    }

    /// Multiply a m/s value by this (03 §10: km/h = ×3.6, knots = ×1.943844).
    var factor: Double {
        switch self {
        case .kmh: 3.6
        case .ms: 1
        case .knots: 1.943844
        }
    }
}

enum AutoRefresh: String, Codable, CaseIterable, Sendable, Identifiable {
    case wifiOnly, always, off

    var id: String { rawValue }

    var title: String {
        switch self {
        case .wifiOnly: "Wi-Fi only"
        case .always: "Always"
        case .off: "Off"
        }
    }
}

/// Appearance: follow the iPhone, or force light or dark.
enum AppTheme: String, Codable, CaseIterable, Sendable, Identifiable {
    case system, light, dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "iPhone"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
}

struct AppSettings: Codable, Equatable, Sendable {
    var units: SpeedUnit = .kmh
    var theme: AppTheme = .system
    var kiteFilter = KiteFilter()
    /// |component| at which overlay colour is full, m/s, adjustable 4–20 (01 said 10; 6 since 2026-12-11).
    var fullScale = AppSettings.defaultFullScale
    var autoRefresh: AutoRefresh = .wifiOnly
    var notificationsOn = true
    /// Notify windows at least this long (hours).
    var minimumWindowHours = NotificationPlanner.defaultMinimumHours
    var onboardingAcknowledged = false
    /// Back up settings, spots and regions to iCloud when the app goes to the background.
    var iCloudBackupOn = true
    /// Spot briefings written by the on-device model (off → the plain template summary).
    var aiBriefingsOn = true
    /// "Ask" in Spots read by the on-device model (off → keyword matching only).
    var aiSearchOn = true
    /// Bumped when a display default changes, so a value saved under the old default can move with it.
    var displayDefaultsVersion = AppSettings.currentDisplayDefaultsVersion

    static let defaultFullScale = 6.0
    static let currentDisplayDefaultsVersion = 2

    init() {}

    /// Missing keys keep their defaults, so adding a setting never resets the others.
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        units = try c.decodeIfPresent(SpeedUnit.self, forKey: .units) ?? d.units
        theme = try c.decodeIfPresent(AppTheme.self, forKey: .theme) ?? d.theme
        kiteFilter = try c.decodeIfPresent(KiteFilter.self, forKey: .kiteFilter) ?? d.kiteFilter
        fullScale = try c.decodeIfPresent(Double.self, forKey: .fullScale) ?? d.fullScale
        autoRefresh = try c.decodeIfPresent(AutoRefresh.self, forKey: .autoRefresh) ?? d.autoRefresh
        notificationsOn = try c.decodeIfPresent(Bool.self, forKey: .notificationsOn) ?? d.notificationsOn
        minimumWindowHours = try c.decodeIfPresent(Int.self, forKey: .minimumWindowHours) ?? d.minimumWindowHours
        onboardingAcknowledged = try c.decodeIfPresent(Bool.self, forKey: .onboardingAcknowledged) ?? d.onboardingAcknowledged
        iCloudBackupOn = try c.decodeIfPresent(Bool.self, forKey: .iCloudBackupOn) ?? d.iCloudBackupOn
        aiBriefingsOn = try c.decodeIfPresent(Bool.self, forKey: .aiBriefingsOn) ?? d.aiBriefingsOn
        aiSearchOn = try c.decodeIfPresent(Bool.self, forKey: .aiSearchOn) ?? d.aiSearchOn
        // Settings saved before version 2 hold the old 10 m/s default; a user-chosen value is kept.
        if try c.decodeIfPresent(Int.self, forKey: .displayDefaultsVersion) == nil, fullScale == 10 {
            fullScale = d.fullScale
        }
    }
}

@MainActor
@Observable
final class SettingsStore {
    var settings: AppSettings {
        didSet { if settings != oldValue { try? file.save(settings) } }
    }

    @ObservationIgnored private let file: JSONFile<AppSettings>

    init(directory: URL) {
        file = JSONFile(url: directory.appending(path: "settings.json"))
        settings = file.load() ?? AppSettings()
    }

    /// Re-reads the file (after a restore from iCloud).
    func reload() {
        settings = file.load() ?? AppSettings()
    }
}
