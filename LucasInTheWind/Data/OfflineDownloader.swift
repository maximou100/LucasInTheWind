//
//  OfflineDownloader.swift
//  LucasInTheWind
//
//  "Download for offline" (01 §4): basemap pack z8–z14, terrain (MapLibre DEM pack z8–z12 for the
//  hillshade, plus our own z12 tiles for the slope maths) and the latest forecasts for all 4 models.
//

import Foundation

/// Bytes a download is expected to take, shown before downloading.
struct DownloadEstimate: Sendable, Equatable {
    let basemapBytes: Int64
    let hillshadeBytes: Int64
    let terrainBytes: Int64
    let forecastBytes: Int64

    var total: Int64 { basemapBytes + hillshadeBytes + terrainBytes + forecastBytes }
}

enum OfflinePlan {
    /// The widest basemap zoom range; `basemapZooms(for:)` trims it to OpenFreeMap's per-download limits.
    static let basemapZooms = 8...14
    /// OpenFreeMap terms (openfreemap.org/tos, checked 2026-12-12): each offline download at most 3,000 tiles
    /// and 50 MB. The byte cap keeps a margin because the tile size is an estimate.
    static let openFreeMapTileLimit = 3_000
    static let openFreeMapByteLimit: Int64 = 45_000_000
    static let hillshadeZooms = 8...12
    /// Measured: fixture terrarium tiles average 37,266 bytes.
    static let terrainTileBytes: Int64 = 37_266
    /// Measured: Open-Meteo region JSON is 52.8–52.9 bytes per cell-hour for every model.
    static let forecastBytesPerCellHour = 53.0
    /// UNVERIFIED (no network in the simulator): OpenFreeMap vector tile size in the Rockies,
    /// plus style, sprite and glyphs. The live size test calibrates these.
    static let basemapTileBytes: Int64 = 30_000
    static let basemapOverheadBytes: Int64 = 1_000_000

    static func tileCount(_ bounds: BoundingBox, zooms: ClosedRange<Int>) -> Int {
        zooms.map { zoom in
            let range = TileRange.covering(bounds, zoom: zoom)
            return range.xs.count * range.ys.count
        }.reduce(0, +)
    }

    /// The deepest zoom range (down to z10) whose basemap download stays inside OpenFreeMap's limits.
    /// Big regions lose zoom 14 (and 13); MapLibre overzooms the coarser tiles.
    static func basemapZooms(for bounds: BoundingBox) -> ClosedRange<Int> {
        for maxZoom in stride(from: basemapZooms.upperBound, through: 10, by: -1) {
            let zooms = basemapZooms.lowerBound...maxZoom
            let tiles = tileCount(bounds, zooms: zooms)
            if tiles <= openFreeMapTileLimit, Int64(tiles) * basemapTileBytes + basemapOverheadBytes <= openFreeMapByteLimit {
                return zooms
            }
        }
        return basemapZooms.lowerBound...10
    }

    static func estimate(_ region: Region, includeBasemap: Bool = true) -> DownloadEstimate {
        let forecast = ModelID.allCases.map { model in
            Double(ForecastStore.estimatedCells(region, model: model) * model.forecastHours) * forecastBytesPerCellHour
        }.reduce(0, +)
        return DownloadEstimate(
            basemapBytes: includeBasemap
                ? Int64(tileCount(region.bounds, zooms: basemapZooms(for: region.bounds))) * basemapTileBytes + basemapOverheadBytes : 0,
            hillshadeBytes: includeBasemap
                ? Int64(tileCount(region.bounds, zooms: hillshadeZooms)) * terrainTileBytes : 0,
            terrainBytes: Int64(tileCount(region.bounds, zooms: SlopeWindMath.terrainZoom...SlopeWindMath.terrainZoom))
                * terrainTileBytes,
            forecastBytes: Int64(forecast)
        )
    }

    /// Least-recently-opened, non-favourite downloads to delete so `needed` more bytes fit under `cap`.
    /// `nil` if even evicting all of them isn't enough.
    static func evictions(records: [RegionRecord], keeping target: String, needed: Int64, cap: Int64) -> [String]? {
        var used = records.compactMap(\.download?.bytes).reduce(0, +)
        var evicted: [String] = []
        let candidates = records
            .filter { $0.download != nil && !$0.isFavourite && $0.id != target }
            .sorted { $0.lastOpened < $1.lastOpened }
        for candidate in candidates where used + needed > cap {
            used -= candidate.download?.bytes ?? 0
            evicted.append(candidate.id)
        }
        return used + needed <= cap ? evicted : nil
    }
}

/// MapLibre offline packs, behind a protocol so tests can fake them.
@MainActor
protocol BasemapPackStore: Sendable {
    /// Downloads a tile-pyramid pack for a style and returns the bytes it took.
    func download(regionID: String, kind: String, styleURL: URL, bounds: BoundingBox,
                  zooms: ClosedRange<Int>) async throws -> Int64
    /// Removes every pack downloaded for a region.
    func remove(regionID: String) async
}

enum OfflineError: Error, Equatable, LocalizedError {
    case unavailableInFixtureMode
    case overStorageCap(neededBytes: Int64, capBytes: Int64)

    var errorDescription: String? {
        switch self {
        case .unavailableInFixtureMode:
            "Fixture data is bundled with the app and always available offline."
        case let .overStorageCap(needed, cap):
            "This download (\(needed.formatted(.byteCount(style: .file)))) doesn't fit under the "
                + "\(cap.formatted(.byteCount(style: .file))) storage cap, even after removing other downloads."
        }
    }
}

/// Downloads everything a region needs offline and measures what it actually took.
actor OfflineDownloader {
    private let forecastStore: ForecastStore
    private let terrainStore: TerrainTileStore
    private let packs: (any BasemapPackStore)?
    private let forecastDirectory: URL
    private let basemapStyleURL: URL?
    private let demTemplate: String
    private let scratchDirectory: URL

    init(forecastStore: ForecastStore, terrainStore: TerrainTileStore, packs: (any BasemapPackStore)?,
         forecastDirectory: URL, basemapStyleURL: URL?, demTemplate: String, scratchDirectory: URL) {
        self.forecastStore = forecastStore
        self.terrainStore = terrainStore
        self.packs = packs
        self.forecastDirectory = forecastDirectory
        self.basemapStyleURL = basemapStyleURL
        self.demTemplate = demTemplate
        self.scratchDirectory = scratchDirectory
    }

    /// Downloads the region and returns the bytes it occupies. `progress` gets 0…1.
    func download(_ region: Region, progress: @Sendable (Double) -> Void = { _ in }) async throws -> Int64 {
        let range = TileRange.covering(region.bounds, zoom: SlopeWindMath.terrainZoom)
        let tiles = range.xs.flatMap { x in range.ys.map { y in (x, y) } }
        let steps = Double(tiles.count + ModelID.allCases.count + 2)
        var done = 0.0

        // Our z12 terrain for the slope maths (cached forever on disk).
        var terrainBytes: Int64 = 0
        for (x, y) in tiles {
            try Task.checkCancellation()
            _ = try await terrainStore.tile(z: range.zoom, x: x, y: y)
            terrainBytes += fileSize(await terrainStore.fileURL(z: range.zoom, x: x, y: y))
            done += 1
            progress(done / steps)
        }

        // The latest forecasts for every model.
        for model in ModelID.allCases {
            try Task.checkCancellation()
            _ = try await forecastStore.load(region, model: model, trigger: .manual)
            done += 1
            progress(done / steps)
        }
        let forecastBytes = directorySize(forecastDirectory.appending(path: region.id, directoryHint: .isDirectory))

        // MapLibre packs: the basemap style, and a DEM-only style so the hillshade tiles are cached too.
        var packBytes: Int64 = 0
        if let packs, let basemapStyleURL {
            packBytes += try await packs.download(regionID: region.id, kind: "basemap", styleURL: basemapStyleURL,
                                                  bounds: region.bounds, zooms: OfflinePlan.basemapZooms(for: region.bounds))
            done += 1
            progress(done / steps)
            packBytes += try await packs.download(regionID: region.id, kind: "hillshade", styleURL: try demStyleURL(),
                                                  bounds: region.bounds, zooms: OfflinePlan.hillshadeZooms)
        }
        progress(1)
        return terrainBytes + forecastBytes + packBytes
    }

    /// Deletes a region's packs, forecasts and the z12 tiles no other kept region needs.
    func removeDownload(_ region: Region, keeping others: [Region]) async {
        if let packs { await packs.remove(regionID: region.id) }
        try? FileManager.default.removeItem(at: forecastDirectory.appending(path: region.id, directoryHint: .isDirectory))
        let zoom = SlopeWindMath.terrainZoom
        let keep = Set(others.flatMap { other -> [GlobalPixel] in
            let r = TileRange.covering(other.bounds, zoom: zoom)
            return r.xs.flatMap { x in r.ys.map { GlobalPixel(x: x, y: $0) } }
        })
        let range = TileRange.covering(region.bounds, zoom: zoom)
        for x in range.xs {
            for y in range.ys where !keep.contains(GlobalPixel(x: x, y: y)) {
                try? FileManager.default.removeItem(at: await terrainStore.fileURL(z: zoom, x: x, y: y))
            }
        }
    }

    /// A style with only the terrarium source, so MapLibre's offline pack caches the hillshade tiles
    /// under the same URLs the live map's runtime DEM source requests.
    private func demStyleURL() throws -> URL {
        let style: [String: Any] = [
            "version": 8,
            "sources": ["terrain-dem": ["type": "raster-dem", "tiles": [demTemplate], "tileSize": 256,
                                        "maxzoom": 12, "encoding": "terrarium"]],
            "layers": [["id": "hillshade", "type": "hillshade", "source": "terrain-dem"]],
        ]
        let url = scratchDirectory.appending(path: "dem-pack-style.json")
        try FileManager.default.createDirectory(at: scratchDirectory, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: style).write(to: url, options: .atomic)
        return url
    }

    private func fileSize(_ url: URL) -> Int64 {
        Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }

    private func directorySize(_ url: URL) -> Int64 {
        guard let files = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.fileSizeKey])
        else { return 0 }
        return files.map(fileSize).reduce(0, +)
    }
}
