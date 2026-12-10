//
//  AppEnvironment.swift
//  LucasInTheWind
//

import Foundation

/// Where the app gets its data.
/// `.fixtures` reads `Fixtures.bundle` and a bundled offline map style and makes zero network requests.
enum AppEnvironment: String, Sendable {
    case fixtures
    case live

    /// Launch argument that selects the mode: `-UseFixtures YES` or `-UseFixtures NO`.
    static let launchArgumentKey = "UseFixtures"

    /// The fixtures were captured at this instant; Fixture mode presents it as "now"
    /// so the scrubber and data age behave deterministically (2026-12-10T05:00Z).
    static let fixtureNow = Date(timeIntervalSince1970: 1_796_878_800)

    /// The mode for this launch.
    static let current = resolve()

    /// `-UseFixtures YES` selects fixtures (UI tests always pass it); otherwise live data.
    static func resolve(defaults: UserDefaults = .standard) -> AppEnvironment {
        defaults.bool(forKey: launchArgumentKey) ? .fixtures : .live
    }

    /// The current time as the app should see it.
    func now() -> Date {
        switch self {
        case .fixtures: AppEnvironment.fixtureNow
        case .live: Date()
        }
    }
}
