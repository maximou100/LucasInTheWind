//
//  ProjectPaths.swift
//  LucasInTheWindTests
//

import Foundation

/// Locations on the Mac's disk. Tests read fixtures and goldens straight from `Handover/`
/// (the simulator shares the Mac's file system), so no bundle copy is needed.
enum ProjectPaths {
    /// The project root: the folder containing `LucasInTheWind.xcodeproj`.
    static let root: URL = URL(filePath: #filePath)
        .deletingLastPathComponent()   // LucasInTheWindTests/
        .deletingLastPathComponent()   // project root

    static let handover = root.appending(path: "Handover", directoryHint: .isDirectory)
    static let fixtures = handover.appending(path: "Fixtures.bundle", directoryHint: .isDirectory)
    static let golden = handover.appending(path: "golden/golden-v1.json")
}
