//
//  LocalStore.swift
//  LucasInTheWind
//
//  Small Codable JSON files in Application Support (04 §Storage). No database needed at this size.
//

import Foundation

struct JSONFile<Value: Codable>: Sendable {
    let url: URL

    func load() -> Value? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Value.self, from: data)
    }

    func save(_ value: Value) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(value).write(to: url, options: .atomic)
    }
}

extension AppPaths {
    /// User data (favourites, pins, regions, settings). Fixture mode keeps its own copy so tests never touch real data.
    static func dataDirectory(for environment: AppEnvironment) -> URL {
        URL.applicationSupportDirectory.appending(path: environment == .fixtures ? "FixtureData" : "UserData",
                                                  directoryHint: .isDirectory)
    }

    /// `-ResetLocalData YES` (UI tests) wipes Fixture-mode user data at launch. Live data is never wiped.
    static func resetFixtureDataIfRequested(defaults: UserDefaults = .standard) {
        guard defaults.bool(forKey: "ResetLocalData") else { return }
        try? FileManager.default.removeItem(at: dataDirectory(for: .fixtures))
    }
}
