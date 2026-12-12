//
//  RegionsStore.swift
//  LucasInTheWind
//

import Foundation
import Observation
import os

private let log = Logger(subsystem: "Max-Leclercq.LucasInTheWind", category: "regions")

/// What was downloaded for offline use, and how big it turned out to be.
struct DownloadRecord: Codable, Sendable, Hashable {
    let date: Date
    let bytes: Int64
    let estimatedBytes: Int64
}

struct RegionRecord: Codable, Sendable, Hashable, Identifiable {
    var region: Region
    /// Favourite regions are the ones refreshed automatically (at most 3) and never evicted.
    var isFavourite = false
    var download: DownloadRecord?
    var lastOpened: Date
    /// Created by panning the map, not by the user; replaced by the next one unless the user kept it
    /// (renamed, favourited or downloaded). Optional so older saved records decode.
    var isAutomatic: Bool?

    var id: String { region.id }
    /// An automatic region the user hasn't kept in any way.
    var isDisposable: Bool { isAutomatic == true && !isFavourite && download == nil }
}

/// The user's regions, persisted to `regions.json` (01 §4).
@MainActor
@Observable
final class RegionsStore {
    private struct Saved: Codable {
        var records: [RegionRecord]
        var activeID: String
    }

    static let maximumFavourites = ForecastStore.autoRefreshRegionLimit

    private(set) var records: [RegionRecord]
    private(set) var activeID: String
    @ObservationIgnored private let file: JSONFile<Saved>
    @ObservationIgnored private let now: () -> Date

    init(directory: URL, now: @escaping () -> Date = { Date() }) {
        file = JSONFile(url: directory.appending(path: "regions.json"))
        self.now = now
        if let saved = file.load(), !saved.records.isEmpty {
            records = saved.records
            activeID = saved.records.contains { $0.id == saved.activeID } ? saved.activeID : saved.records[0].id
        } else {
            records = [RegionRecord(region: .bowSummit, lastOpened: now())]
            activeID = Region.bowSummit.id
        }
    }

    /// Re-reads the file (after a restore from iCloud).
    func reload() {
        guard let saved = file.load(), !saved.records.isEmpty else { return }
        records = saved.records
        activeID = saved.records.contains { $0.id == saved.activeID } ? saved.activeID : saved.records[0].id
    }

    var active: Region {
        record(activeID)?.region ?? .bowSummit
    }

    func record(_ id: String) -> RegionRecord? {
        records.first { $0.id == id }
    }

    var favouriteCount: Int { records.filter(\.isFavourite).count }

    var downloadedBytes: Int64 {
        records.compactMap(\.download?.bytes).reduce(0, +)
    }

    /// The first region containing a point (the active one first).
    func region(containingLat lat: Double, lon: Double) -> Region? {
        if active.bounds.contains(lat: lat, lon: lon) { return active }
        return records.first { $0.region.bounds.contains(lat: lat, lon: lon) }?.region
    }

    func add(_ region: Region, automatic: Bool = false) {
        guard record(region.id) == nil else { return }
        records.append(RegionRecord(region: region, lastOpened: now(), isAutomatic: automatic ? true : nil))
        save()
    }

    /// Removes automatic regions the user didn't keep, except the active one.
    func pruneDisposable() {
        let before = records.count
        records.removeAll { $0.isDisposable && $0.id != activeID }
        if records.count != before { save() }
    }

    func activate(_ id: String) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        activeID = id
        records[index].lastOpened = now()
        save()
    }

    /// Removes a region; its download must be removed first. The last region can't be removed.
    /// Removing the active region makes the most recently opened other region active.
    func remove(_ id: String) {
        guard records.count > 1, records.contains(where: { $0.id == id }) else { return }
        records.removeAll { $0.id == id }
        if id == activeID, let next = records.max(by: { $0.lastOpened < $1.lastOpened }) {
            activeID = next.id
        }
        save()
    }

    /// Renames a region; blank names are ignored.
    func rename(_ id: String, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = records.firstIndex(where: { $0.id == id }) else { return }
        records[index].region.name = trimmed
        records[index].isAutomatic = nil   // a named region is one the user keeps
        save()
    }

    /// Returns false when the favourite limit (3) is already reached.
    @discardableResult
    func setFavourite(_ id: String, _ favourite: Bool) -> Bool {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return false }
        if favourite, !records[index].isFavourite, favouriteCount >= Self.maximumFavourites { return false }
        records[index].isFavourite = favourite
        save()
        return true
    }

    func setDownload(_ id: String, _ download: DownloadRecord?) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        records[index].download = download
        save()
    }

    private func save() {
        do {
            try file.save(Saved(records: records, activeID: activeID))
        } catch {
            log.error("Saving regions failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
