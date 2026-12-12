//
//  CloudBackup.swift
//  LucasInTheWind
//
//  Backs up the user's own data (settings, spots and pins, regions) to iCloud key-value storage.
//  No server and no account of our own: the data goes to the user's iCloud, nowhere else.
//  Forecasts, terrain and offline maps are not backed up; they can always be downloaded again.
//

import Foundation
import Observation
import os
import UIKit

private let log = Logger(subsystem: "Max-Leclercq.LucasInTheWind", category: "backup")

/// Where backups are kept: iCloud key-value storage in the app, a dictionary in tests.
protocol BackupStorage: AnyObject {
    func data(forKey key: String) -> Data?
    func setData(_ data: Data, forKey key: String)
    @discardableResult func synchronize() -> Bool
}

/// iCloud key-value storage (1 MB in total; our files are a few kB).
final class ICloudKeyValueStorage: BackupStorage {
    private let store = NSUbiquitousKeyValueStore.default

    func data(forKey key: String) -> Data? { store.data(forKey: key) }
    func setData(_ data: Data, forKey key: String) { store.set(data, forKey: key) }
    func synchronize() -> Bool { store.synchronize() }
}

@MainActor
@Observable
final class CloudBackup {
    /// What the last backup was: when, and from which device.
    struct Info: Codable, Equatable {
        var date: Date
        var device: String
    }

    enum BackupError: Error, Equatable, LocalizedError {
        case unavailable
        case nothingToRestore

        var errorDescription: String? {
            switch self {
            case .unavailable: "iCloud isn't available. Sign in to iCloud in the iPhone's Settings."
            case .nothingToRestore: "There's no backup in iCloud yet."
            }
        }
    }

    /// The user-data files that are backed up (everything else can be downloaded again).
    static let fileNames = ["settings.json", "spots.json", "regions.json"]
    private static let infoKey = "backup.info"
    private static func key(for file: String) -> String { "backup.file.\(file)" }

    /// The backup currently in iCloud, if any.
    private(set) var info: Info?
    private(set) var lastError: String?
    /// `false` in Fixture mode (test data is never backed up) or when the iPhone isn't signed in to iCloud.
    let isAvailable: Bool

    @ObservationIgnored private let storage: BackupStorage?
    @ObservationIgnored private let directory: URL
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let deviceName: String

    init(storage: BackupStorage?, directory: URL, deviceName: String = UIDevice.current.name,
         now: @escaping () -> Date = { Date() }) {
        self.storage = storage
        self.directory = directory
        self.deviceName = deviceName
        self.now = now
        isAvailable = storage != nil
        storage?.synchronize()
        refreshInfo()
    }

    /// The live app's backup: iCloud when signed in, otherwise none.
    static func live(directory: URL) -> CloudBackup {
        let signedIn = FileManager.default.ubiquityIdentityToken != nil
        return CloudBackup(storage: signedIn ? ICloudKeyValueStorage() : nil, directory: directory)
    }

    func refreshInfo() {
        info = storage?.data(forKey: Self.infoKey).flatMap { try? JSONDecoder().decode(Info.self, from: $0) }
    }

    /// Copies the user-data files to iCloud. Missing files are skipped (nothing changed yet).
    func backUp() throws {
        guard let storage else { throw BackupError.unavailable }
        for name in Self.fileNames {
            guard let data = try? Data(contentsOf: directory.appending(path: name)) else { continue }
            storage.setData(data, forKey: Self.key(for: name))
        }
        let info = Info(date: now(), device: deviceName)
        storage.setData(try JSONEncoder().encode(info), forKey: Self.infoKey)
        storage.synchronize()
        self.info = info
        lastError = nil
        log.info("Backed up to iCloud")
    }

    /// Backs up, recording (not throwing) a failure; used when the app goes to the background.
    func backUpQuietly() {
        do { try backUp() } catch {
            lastError = error.localizedDescription
            log.error("Backup failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Writes the backed-up files over the local ones. The caller reloads the stores.
    func restore() throws {
        guard let storage else { throw BackupError.unavailable }
        storage.synchronize()
        refreshInfo()
        let files = Self.fileNames.compactMap { name in storage.data(forKey: Self.key(for: name)).map { (name, $0) } }
        guard info != nil, !files.isEmpty else { throw BackupError.nothingToRestore }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (name, data) in files {
            try data.write(to: directory.appending(path: name), options: .atomic)
        }
        lastError = nil
        log.info("Restored \(files.count) files from iCloud")
    }

    /// True on a fresh install: none of the user-data files exist yet.
    var hasNoLocalData: Bool {
        Self.fileNames.allSatisfy { !FileManager.default.fileExists(atPath: directory.appending(path: $0).path) }
    }
}

extension AppPaths {
    /// Keeps re-downloadable data (forecast and terrain caches, offline scratch files) out of the iPhone's
    /// own iCloud Backup, so it doesn't fill the user's iCloud storage.
    static func excludeCachesFromBackup() {
        var url = cacheDirectory
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }
}
