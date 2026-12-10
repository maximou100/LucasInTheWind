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

    /// An explicit `-UseFixtures` argument wins. Without one, DEBUG builds use fixtures
    /// until the live data layer exists (M2); release builds use live data.
    static func resolve(defaults: UserDefaults = .standard) -> AppEnvironment {
        if defaults.object(forKey: launchArgumentKey) != nil {
            return defaults.bool(forKey: launchArgumentKey) ? .fixtures : .live
        }
        #if DEBUG
        return .fixtures
        #else
        return .live
        #endif
    }

    /// The current time as the app should see it.
    func now() -> Date {
        switch self {
        case .fixtures: AppEnvironment.fixtureNow
        case .live: Date()
        }
    }
}
