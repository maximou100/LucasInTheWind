//
//  FixtureSource.swift
//  LucasInTheWind
//

import Foundation

/// Locates `Fixtures.bundle` (Handover/Fixtures.bundle, copied whole into the app).
/// Names are exact-case: device file systems are case-sensitive.
enum FixtureBundle {
    /// A file that only exists if the bundle's folder structure survived the copy.
    static let probePath = "terrain/12/720/1356.png"

    static func url(in bundle: Bundle = .main) -> URL? {
        bundle.url(forResource: "Fixtures", withExtension: "bundle")
    }

    /// True when the bundle is present with its subfolders intact (not flattened).
    static func isIntact(in bundle: Bundle = .main) -> Bool {
        guard let root = url(in: bundle) else { return false }
        let probe = root.appending(path: probePath)
        return FileManager.default.fileExists(atPath: probe.path(percentEncoded: false))
    }
}
