//
//  AppModel.swift
//  LucasInTheWind
//

import Foundation
import Observation

/// Offline downloads with the storage cap (01 §4: default 1 GB, LRU eviction of non-favourite regions).
@MainActor
@Observable
final class OfflineManager {
    static let defaultCapBytes: Int64 = 1_000_000_000

    let regions: RegionsStore
    var capBytes = OfflineManager.defaultCapBytes
    private(set) var progress: [String: Double] = [:]
    private(set) var errors: [String: String] = [:]
    @ObservationIgnored private let downloader: OfflineDownloader?
    @ObservationIgnored private let includesBasemap: Bool

    init(regions: RegionsStore, downloader: OfflineDownloader?, includesBasemap: Bool) {
        self.regions = regions
        self.downloader = downloader
        self.includesBasemap = includesBasemap
    }

    /// Downloads are a Live-mode feature; Fixture data is bundled.
    var isAvailable: Bool { downloader != nil }

    func estimate(_ region: Region) -> DownloadEstimate {
        OfflinePlan.estimate(region, includeBasemap: includesBasemap)
    }

    func isDownloading(_ id: String) -> Bool { progress[id] != nil }

    func download(_ id: String) async {
        guard let record = regions.record(id) else { return }
        errors[id] = nil
        guard let downloader else {
            errors[id] = OfflineError.unavailableInFixtureMode.localizedDescription
            return
        }
        let estimate = estimate(record.region).total
        let alreadyUsed = record.download?.bytes ?? 0
        guard let evictions = OfflinePlan.evictions(records: regions.records, keeping: id,
                                                    needed: estimate - alreadyUsed, cap: capBytes) else {
            errors[id] = OfflineError.overStorageCap(neededBytes: estimate, capBytes: capBytes).localizedDescription
            return
        }
        for evicted in evictions {
            await removeDownload(evicted)
        }

        progress[id] = 0
        defer { progress[id] = nil }
        do {
            let bytes = try await downloader.download(record.region) { fraction in
                Task { @MainActor in
                    if self.progress[id] != nil { self.progress[id] = fraction }
                }
            }
            regions.setDownload(id, DownloadRecord(date: Date(), bytes: bytes, estimatedBytes: estimate))
        } catch {
            errors[id] = error.localizedDescription
        }
    }

    func removeDownload(_ id: String) async {
        guard let record = regions.record(id), let downloader else { return }
        let others = regions.records.filter { $0.id != id && ($0.download != nil || $0.id == regions.activeID) }
        await downloader.removeDownload(record.region, keeping: others.map(\.region))
        regions.setDownload(id, nil)
    }
}

/// Everything the app shares for one launch.
@MainActor
@Observable
final class AppModel {
    let environment: AppEnvironment
    let sources: DataSources
    let map: MapViewModel
    let spots: SpotsStore
    let regions: RegionsStore
    let offline: OfflineManager
    let glanceables: GlanceablesService
    let settings: SettingsStore
    /// iCloud backup of settings, spots and regions (Live mode only).
    let backup: CloudBackup
    /// On-device model, or the fake when launched with `-FakeBriefing valid|invalid` (UI tests).
    let briefingGenerator: any BriefingGenerator

    init(environment: AppEnvironment) {
        if environment == .fixtures { AppPaths.resetFixtureDataIfRequested() }
        let dataDirectory = AppPaths.dataDirectory(for: environment)
        let sources = DataSources.make(for: environment)
        self.environment = environment
        self.sources = sources
        if environment == .live {
            MapConfiguration.limitTileConnections()
            AppPaths.excludeCachesFromBackup()
            backup = CloudBackup.live(directory: dataDirectory)
            // A fresh install with a backup in iCloud starts from it.
            if backup.hasNoLocalData, backup.info != nil { try? backup.restore() }
        } else {
            backup = CloudBackup(storage: nil, directory: dataDirectory)
        }
        regions = RegionsStore(directory: dataDirectory)
        settings = SettingsStore(directory: dataDirectory)
        // UI tests skip the one-time welcome screen.
        if UserDefaults.standard.bool(forKey: "SkipOnboarding") { settings.settings.onboardingAcknowledged = true }
        spots = SpotsStore(directory: dataDirectory, seed: SpotsStore.bundledSeed())
        map = MapViewModel(environment: environment, sources: sources, region: regions.active)

        var downloader: OfflineDownloader?
        if environment == .live, let forecastStore = sources.forecastStore, let terrainStore = sources.terrainStore {
            downloader = OfflineDownloader(
                forecastStore: forecastStore, terrainStore: terrainStore, packs: MapLibrePackStore(),
                forecastDirectory: AppPaths.cacheDirectory.appending(path: "forecast", directoryHint: .isDirectory),
                basemapStyleURL: MapConfiguration.liveStyleURL, demTemplate: MapConfiguration.liveDEMTemplate,
                scratchDirectory: AppPaths.cacheDirectory.appending(path: "offline", directoryHint: .isDirectory))
        }
        offline = OfflineManager(regions: regions, downloader: downloader, includesBasemap: environment == .live)
        if let fake = UserDefaults.standard.string(forKey: "FakeBriefing").flatMap(FakeBriefingGenerator.Mode.init) {
            briefingGenerator = FakeBriefingGenerator(mode: fake)
        } else {
            briefingGenerator = OnDeviceBriefingGenerator()
        }
        glanceables = GlanceablesService(environment: environment, sources: sources, spots: spots, regions: regions,
                                         map: map, notifier: WindowNotifier(directory: dataDirectory))
        applySettings()
    }

    /// Replaces settings, spots and regions with the iCloud backup and reloads everything from it.
    /// Offline downloads belong to one iPhone, so restored regions start as not downloaded.
    func restoreFromBackup() throws {
        try backup.restore()
        settings.reload()
        spots.reload()
        regions.reload()
        for record in regions.records where record.download != nil {
            regions.setDownload(record.id, nil)
        }
        applySettings()
        map.show(region: regions.active)
    }

    /// Backs up when the app leaves the screen, if the user wants backups.
    func backUpIfEnabled() {
        guard settings.settings.iCloudBackupOn, backup.isAvailable else { return }
        backup.backUpQuietly()
    }

    /// Pushes Settings into the map overlay and the glanceables.
    func applySettings() {
        let s = settings.settings
        map.settings.filter = s.kiteFilter
        map.settings.fullScale = s.fullScale
        glanceables.units = s.units
        glanceables.notificationsOn = s.notificationsOn
        glanceables.minimumWindowHours = s.minimumWindowHours
    }

    /// Opens a spot by id (App Intents, Spotlight).
    func showSpot(id: String) {
        guard let spot = spots.spot(id: id) else { return }
        show(spot)
    }

    func open(regionID: String, moveCamera: Bool = true) {
        regions.activate(regionID)
        map.show(region: regions.active, moveCamera: moveCamera)
    }

    // MARK: Following the map

    /// Below this zoom a 40 km region is too small on screen to be worth fetching.
    static let autoRegionMinimumZoom = 8.0
    /// How long the map must rest before the data follows it (a fling or a few quick pans cost nothing).
    static let autoRegionDelay: Duration = .seconds(1.5)
    @ObservationIgnored private var followTask: Task<Void, Never>?

    /// The user panned, zoomed or is following their location: once the map rests with its centre
    /// outside the region on the map, switch to a region that contains the centre.
    func userMovedMap(lat: Double, lon: Double, zoom: Double) {
        followTask?.cancel()
        guard !regions.active.bounds.contains(lat: lat, lon: lon) else { return }
        followTask = Task { [weak self] in
            try? await Task.sleep(for: Self.autoRegionDelay)
            guard !Task.isCancelled else { return }
            self?.followMap(lat: lat, lon: lon, zoom: zoom)
        }
    }

    /// A saved region containing the point if there is one; otherwise (zoomed in, Live data) a new automatic
    /// region there, replacing the previous automatic one. The camera stays where the user put it.
    func followMap(lat: Double, lon: Double, zoom: Double) {
        if let region = regions.region(containingLat: lat, lon: lon) {
            open(regionID: region.id, moveCamera: false)
            regions.pruneDisposable()
            return
        }
        // Fixture data covers Bow Summit only; elsewhere a new region would have nothing to show.
        guard zoom >= Self.autoRegionMinimumZoom, environment == .live else { return }
        let id = "auto-\(UUID().uuidString.prefix(8).lowercased())"
        let name = String(format: "Map area %.2f, %.2f", lat, lon)
        regions.add(Region.around(lat: lat, lon: lon, id: id, name: name), automatic: true)
        open(regionID: id, moveCamera: false)
        regions.pruneDisposable()
    }

    /// Shows a spot's forecast, switching to (or creating) a region that contains it.
    func show(_ spot: Spot) {
        if let region = regions.region(containingLat: spot.lat, lon: spot.lon) {
            if region.id != regions.activeID { open(regionID: region.id) }
        } else {
            let region = Region.around(lat: spot.lat, lon: spot.lon, id: "region-\(spot.id)", name: spot.name)
            regions.add(region)
            open(regionID: region.id)
        }
        map.selectPoint(lat: spot.lat, lon: spot.lon, spotID: spot.id)
    }

    /// Deletes a region and its offline download. If it was on the map, the map moves to the next region.
    func deleteRegion(_ id: String) async {
        guard regions.records.count > 1 else { return }
        let wasActive = id == regions.activeID
        if regions.record(id)?.download != nil {
            await offline.removeDownload(id)
        }
        regions.remove(id)
        if wasActive { map.show(region: regions.active) }
    }

    /// Renames a region, keeping the map's copy in step.
    func renameRegion(_ id: String, to name: String) {
        regions.rename(id, to: name)
        if id == map.region.id, let region = regions.record(id)?.region { map.renameRegion(region.name) }
    }

    /// A 40 × 40 km region centred on the visible map.
    func addRegionAtMapCentre() {
        let centre = map.cameraCentre ?? map.region.centre
        let id = "region-\(UUID().uuidString.prefix(8).lowercased())"
        let name = String(format: "Region at %.2f, %.2f", centre.lat, centre.lon)
        let region = Region.around(lat: centre.lat, lon: centre.lon, id: id, name: name)
        regions.add(region)
        open(regionID: region.id)
    }
}
