//
//  SpotsRegionsOfflineTests.swift
//  LucasInTheWindTests
//
//  M5: spots, favourites, regions, offline download and the storage cap.
//

import Foundation
import Synchronization
import Testing
@testable import LucasInTheWind

@MainActor
struct SpotsStoreTests {
    private let seed = SpotsStore.bundledSeed(root: ProjectPaths.fixtures)

    @Test func seedHas80UniqueSpots() {
        #expect(seed.count == 80)
        #expect(Set(seed.map(\.id)).count == 80)
        #expect(seed.allSatisfy { !$0.isUserPin })
    }

    /// Exit test (unit): favourites and pins survive a new store instance, i.e. a relaunch.
    @Test func favouritesAndPinsPersistAcrossInstances() throws {
        let directory = try makeTemporaryDirectory()
        let first = SpotsStore(directory: directory, seed: seed)
        first.toggleFavourite("bow-lake-and-bow-glacier-flats")
        let pin = first.addPin(name: "  Lucas's ridge ", lat: 51.7, lon: -116.5, favourite: true)

        let relaunched = SpotsStore(directory: directory, seed: seed)
        #expect(relaunched.isFavourite("bow-lake-and-bow-glacier-flats"))
        #expect(relaunched.isFavourite(pin.id))
        #expect(relaunched.pins.map(\.name) == ["Lucas's ridge"])
        #expect(relaunched.all.count == 81)

        relaunched.toggleFavourite("bow-lake-and-bow-glacier-flats")
        #expect(!SpotsStore(directory: directory, seed: seed).isFavourite("bow-lake-and-bow-glacier-flats"))
    }

    @Test func onlyUserPinsCanBeDeleted() throws {
        let store = SpotsStore(directory: try makeTemporaryDirectory(), seed: seed)
        let seedSpot = try #require(store.spot(id: "hector-lake"))
        store.delete(seedSpot)
        #expect(store.spot(id: "hector-lake") != nil)
        let pin = store.addPin(name: "Temp", lat: 51, lon: -116, favourite: true)
        store.delete(pin)
        #expect(store.spot(id: pin.id) == nil)
        #expect(!store.isFavourite(pin.id))
    }

    @Test func tappedPointFindsTheNearbySpot() throws {
        let store = SpotsStore(directory: try makeTemporaryDirectory(), seed: seed)
        let hector = try #require(store.spot(id: "hector-lake"))
        #expect(store.spot(nearLat: hector.lat + 0.0005, lon: hector.lon)?.id == "hector-lake")
        #expect(store.spot(nearLat: hector.lat + 0.05, lon: hector.lon) == nil)
    }
}

@MainActor
struct RegionsStoreTests {
    @Test func startsWithBowSummitAndPersists() throws {
        let directory = try makeTemporaryDirectory()
        let store = RegionsStore(directory: directory)
        #expect(store.active == .bowSummit)
        let other = Region.around(lat: 51.43, lon: -116.18, id: "lake-louise", name: "Lake Louise")
        store.add(other)
        store.activate(other.id)
        #expect(store.setFavourite(other.id, true))

        let relaunched = RegionsStore(directory: directory)
        #expect(relaunched.activeID == "lake-louise")
        #expect(relaunched.record("lake-louise")?.isFavourite == true)
        #expect(relaunched.records.count == 2)
    }

    @Test func atMostThreeFavourites() throws {
        let store = RegionsStore(directory: try makeTemporaryDirectory())
        for i in 0..<4 {
            store.add(.around(lat: 51 + Double(i) * 0.2, lon: -116, id: "r\(i)", name: "R\(i)"))
        }
        #expect(store.setFavourite("r0", true) && store.setFavourite("r1", true) && store.setFavourite("r2", true))
        #expect(!store.setFavourite("r3", true))
        #expect(store.favouriteCount == 3)
    }

    @Test func renameAndDeleteIncludingTheActiveRegion() throws {
        let directory = try makeTemporaryDirectory()
        var now = Date(timeIntervalSince1970: 0)
        let store = RegionsStore(directory: directory, now: { now })
        store.rename("bow-summit", to: "  ")                  // blank: ignored
        store.rename("bow-summit", to: "  Bow Pass ")
        #expect(store.active.name == "Bow Pass")

        store.remove("bow-summit")                            // the last region stays
        #expect(store.records.count == 1)

        now += 60
        store.add(.around(lat: 51.43, lon: -116.18, id: "louise", name: "Louise"))
        now += 60
        store.add(.around(lat: 51.2, lon: -116.0, id: "kootenay", name: "Kootenay"))
        store.activate("kootenay")
        store.activate("bow-summit")                          // most recent → kootenay is next in line
        store.remove("bow-summit")
        #expect(store.activeID == "kootenay")
        #expect(store.record("bow-summit") == nil)

        let relaunched = RegionsStore(directory: directory)
        #expect(relaunched.records.map(\.id) == ["louise", "kootenay"])
        #expect(relaunched.activeID == "kootenay")
    }

    /// Regions made by panning: only the latest one is kept unless the user renamed, favourited or downloaded one.
    @Test func automaticRegionsAreReplacedUnlessKept() throws {
        let directory = try makeTemporaryDirectory()
        let store = RegionsStore(directory: directory)
        store.add(.around(lat: 51.0, lon: -116.0, id: "auto-a", name: "A"), automatic: true)
        store.activate("auto-a")
        store.add(.around(lat: 52.0, lon: -117.0, id: "auto-b", name: "B"), automatic: true)
        store.activate("auto-b")
        store.pruneDisposable()
        #expect(store.records.map(\.id) == ["bow-summit", "auto-b"])   // A replaced, the user's region kept

        store.rename("auto-b", to: "Kept")
        store.add(.around(lat: 53.0, lon: -118.0, id: "auto-c", name: "C"), automatic: true)
        store.activate("auto-c")
        store.pruneDisposable()
        #expect(store.records.map(\.id) == ["bow-summit", "auto-b", "auto-c"])
        #expect(store.record("auto-b")?.isDisposable == false)
        #expect(store.record("auto-c")?.isDisposable == true)
        #expect(RegionsStore(directory: directory).record("auto-c")?.isAutomatic == true)
    }

    @Test func regionAroundASpotIs40By40Km() {
        let region = Region.around(lat: 51.67, lon: -116.46, id: "x", name: "X")
        let size = region.sizeKm
        #expect(abs(size.width - 40) < 0.5 && abs(size.height - 40) < 0.5)
        #expect(Region.around(lat: 51, lon: -116, sideKm: 200, id: "y", name: "Y").sizeKm.height < 80.5)
    }
}

struct OfflinePlanTests {
    @Test func estimateForBowSummit() {
        let estimate = OfflinePlan.estimate(.bowSummit)
        #expect(estimate.terrainBytes == 36 * OfflinePlan.terrainTileBytes)
        let forecast = ModelID.allCases.map { Double(ForecastStore.estimatedCells(.bowSummit, model: $0) * $0.forecastHours) * 53 }
            .reduce(0, +)
        #expect(estimate.forecastBytes == Int64(forecast))
        #expect(estimate.basemapBytes > 0 && estimate.hillshadeBytes > 0)
        #expect(OfflinePlan.estimate(.bowSummit, includeBasemap: false).basemapBytes == 0)
    }

    /// OpenFreeMap allows at most 3,000 tiles and 50 MB per offline download.
    @Test func basemapDownloadsStayInsideOpenFreeMapLimits() {
        for side in [40.0, 80.0] {
            let region = Region.around(lat: 51.5, lon: -116.2, sideKm: side, id: "r", name: "R")
            let zooms = OfflinePlan.basemapZooms(for: region.bounds)
            let tiles = OfflinePlan.tileCount(region.bounds, zooms: zooms)
            #expect(tiles <= OfflinePlan.openFreeMapTileLimit, "\(side) km: \(tiles) tiles")
            #expect(OfflinePlan.estimate(region).basemapBytes <= 50_000_000)
            if side == 40 { #expect(zooms == 8...14) }   // a default region keeps full detail
        }
    }

    @Test func evictsLeastRecentlyOpenedNonFavouritesFirst() {
        let now = Date()
        func record(_ id: String, bytes: Int64, ageHours: Double, favourite: Bool = false) -> RegionRecord {
            RegionRecord(region: .around(lat: 51, lon: -116, id: id, name: id), isFavourite: favourite,
                         download: DownloadRecord(date: now, bytes: bytes, estimatedBytes: bytes),
                         lastOpened: now.addingTimeInterval(-ageHours * 3600))
        }
        let records = [record("old", bytes: 300, ageHours: 48), record("fav", bytes: 300, ageHours: 96, favourite: true),
                       record("recent", bytes: 300, ageHours: 1)]
        #expect(OfflinePlan.evictions(records: records, keeping: "new", needed: 200, cap: 1000) == ["old"])
        #expect(OfflinePlan.evictions(records: records, keeping: "new", needed: 100, cap: 1000) == [])
        #expect(OfflinePlan.evictions(records: records, keeping: "new", needed: 500, cap: 1000) == ["old", "recent"])
        #expect(OfflinePlan.evictions(records: records, keeping: "new", needed: 800, cap: 1000) == nil)  // favourite stays
    }
}

@MainActor
@Suite(.serialized) struct OfflineTests {

    private func downloader(_ sources: DataSources, _ directory: URL, packs: FakePackStore) -> OfflineDownloader {
        OfflineDownloader(forecastStore: sources.forecastStore!, terrainStore: sources.terrainStore!, packs: packs,
                          forecastDirectory: directory.appending(path: "forecast", directoryHint: .isDirectory),
                          basemapStyleURL: MapConfiguration.liveStyleURL, demTemplate: MapConfiguration.liveDEMTemplate,
                          scratchDirectory: directory.appending(path: "offline", directoryHint: .isDirectory))
    }

    /// M5 exit test: with every request failing, a downloaded region still renders the overlay and the sheet.
    /// (The MapLibre basemap pack itself can only be checked on a device with network for the download.)
    @Test func downloadedRegionWorksWithTheNetworkDown() async throws {
        let directory = try makeTemporaryDirectory()
        let clock = TestClock()
        let online = DataSources.live(transport: StubTransport(StubTransport.fixturesWithTerrain),
                                      cacheDirectory: directory, clock: { clock.now })
        let packs = FakePackStore()
        let bytes = try await downloader(online, directory, packs: packs).download(.bowSummit)
        #expect(bytes > 36 * 30_000)
        #expect(packs.downloads.map(\.kind) == ["basemap", "hillshade"])

        // A day later, offline: refreshes are attempted, fail, and the downloaded data is used.
        clock.advance(by: 24 * 3600)
        let attemptsBefore = FailingURLProtocol.attempts.withLock { $0 }
        let offline = DataSources.live(transport: FailingURLProtocol.session(), cacheDirectory: directory,
                                       clock: { clock.now })
        let viewModel = MapViewModel(environment: .live, sources: offline, region: .bowSummit,
                                     now: { AppEnvironment.fixtureNow })
        viewModel.prefetchEnabled = false
        await viewModel.load()
        #expect(viewModel.loadError == nil)
        #expect(Set(viewModel.forecasts.keys) == Set(ModelID.allCases))

        await viewModel.refreshOverlay()
        guard case .shown(let key, _) = viewModel.overlayState else {
            Issue.record("no overlay offline: \(viewModel.overlayAccessibilityValue)")
            return
        }
        #expect(key.model == .hrdps)

        let golden = try Golden.load()
        let sample = try #require(golden.samples.first { $0.name == "Bow Summit area" })
        let expected = try #require(sample.wind.first { $0.model == "hrdps" && $0.hourIndex == 12 }?.result)
        let forecast = try await viewModel.pointForecast(lat: sample.lat, lon: sample.lon)
        let hour = try #require(forecast.hour(.hrdps, at: 12)?.slope)
        #expect(abs(hour.up - expected.up) <= 1e-6)

        #expect(FailingURLProtocol.attempts.withLock { $0 } > attemptsBefore, "the network was never tried")
    }

    @Test func storageCapEvictsTheOlderNonFavouriteDownload() async throws {
        let directory = try makeTemporaryDirectory()
        let sources = DataSources.live(transport: StubTransport(StubTransport.fixturesWithTerrain),
                                       cacheDirectory: directory)
        let regions = RegionsStore(directory: directory)
        let manager = OfflineManager(regions: regions, downloader: downloader(sources, directory, packs: FakePackStore()),
                                     includesBasemap: true)
        let other = Region.around(lat: 51.43, lon: -116.18, id: "lake-louise", name: "Lake Louise")
        regions.add(other)
        await manager.download(Region.bowSummit.id)
        let bowBytes = try #require(regions.record(Region.bowSummit.id)?.download?.bytes)
        // Room for the second download's estimate, but not alongside the first download.
        manager.capBytes = manager.estimate(other).total + bowBytes - 1
        regions.activate(other.id)
        await manager.download(other.id)
        #expect(manager.errors[other.id] == nil)
        #expect(regions.record(other.id)?.download != nil)
        #expect(regions.record(Region.bowSummit.id)?.download == nil, "the older download should be evicted")

        // A favourite is never evicted: the next download doesn't fit beside it.
        let otherBytes = try #require(regions.record(other.id)?.download?.bytes)
        manager.capBytes = manager.estimate(.bowSummit).total + otherBytes - 1
        regions.setFavourite(other.id, true)
        await manager.download(Region.bowSummit.id)
        #expect(manager.errors[Region.bowSummit.id] != nil)
        #expect(regions.record(other.id)?.download != nil)
    }

    @Test func downloadsAreUnavailableInFixtureMode() async throws {
        let regions = RegionsStore(directory: try makeTemporaryDirectory())
        let manager = OfflineManager(regions: regions, downloader: nil, includesBasemap: false)
        #expect(!manager.isAvailable)
        await manager.download(Region.bowSummit.id)
        #expect(manager.errors[Region.bowSummit.id] == OfflineError.unavailableInFixtureMode.localizedDescription)
    }
}

/// M5 exit test (live): the size estimate is within ±30 % of the real download. Needs the network.
@MainActor
@Suite(.tags(.live), .enabled(if: ProcessInfo.processInfo.environment["LIVE_TESTS"] == "1"))
struct LiveOfflineSizeTests {
    @Test func estimateWithin30PercentOfActual() async throws {
        let directory = try makeTemporaryDirectory()
        let sources = DataSources.live(transport: URLSession.shared, cacheDirectory: directory)
        let downloader = OfflineDownloader(
            forecastStore: sources.forecastStore!, terrainStore: sources.terrainStore!, packs: MapLibrePackStore(),
            forecastDirectory: directory.appending(path: "forecast", directoryHint: .isDirectory),
            basemapStyleURL: MapConfiguration.liveStyleURL, demTemplate: MapConfiguration.liveDEMTemplate,
            scratchDirectory: directory.appending(path: "offline", directoryHint: .isDirectory))
        let estimate = OfflinePlan.estimate(.bowSummit).total
        let actual = try await downloader.download(.bowSummit)
        await MapLibrePackStore().remove(regionID: Region.bowSummit.id)
        print("OFFLINE SIZE: estimate \(estimate) bytes, actual \(actual) bytes, ratio \(Double(actual) / Double(estimate))")
        #expect(abs(Double(actual) - Double(estimate)) <= 0.3 * Double(estimate))
    }
}
