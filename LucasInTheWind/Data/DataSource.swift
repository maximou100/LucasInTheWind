//
//  DataSource.swift
//  LucasInTheWind
//

import Foundation

/// Where forecasts come from: the live store (network + cache) or the bundled fixtures.
protocol ForecastSource: Sendable {
    func region(_ region: Region, model: ModelID) async throws -> RegionForecast
    func point(lat: Double, lon: Double) async throws -> [ModelID: PointSeries]
    func runInfo(_ model: ModelID) async throws -> RunInfo?
}

/// Where elevation tiles come from.
protocol TerrainSource: Sendable {
    func tile(z: Int, x: Int, y: Int) async throws -> ElevationTile
}

extension TerrainSource {
    /// All tiles in an inclusive tile range, fetched concurrently, as one mosaic.
    func mosaic(zoom: Int, xs: ClosedRange<Int>, ys: ClosedRange<Int>) async throws -> TerrainMosaic {
        let tiles = try await withThrowingTaskGroup(of: ElevationTile.self) { group in
            for x in xs {
                for y in ys {
                    group.addTask { try await self.tile(z: zoom, x: x, y: y) }
                }
            }
            var tiles: [ElevationTile] = []
            for try await tile in group { tiles.append(tile) }
            return tiles
        }
        return TerrainMosaic(zoom: zoom, tiles: tiles)
    }
}

/// Minimal HTTP GET, injectable so tests never touch the network.
protocol HTTPTransport: Sendable {
    func get(_ url: URL) async throws -> (Data, HTTPURLResponse)
}

extension URLSession: HTTPTransport {
    func get(_ url: URL) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await data(from: url)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }
}

/// On-disk locations (04 §Storage).
enum AppPaths {
    /// `Application Support/Cache`.
    static var cacheDirectory: URL {
        URL.applicationSupportDirectory.appending(path: "Cache", directoryHint: .isDirectory)
    }
}

/// The sources the app uses for one launch.
struct DataSources: Sendable {
    let forecast: any ForecastSource
    let terrain: any TerrainSource
    /// The live stores (nil in Fixture mode), shared with the offline downloader.
    var forecastStore: ForecastStore?
    var terrainStore: TerrainTileStore?

    static func make(for environment: AppEnvironment) -> DataSources {
        switch environment {
        case .fixtures:
            // Zero network: both sources read Fixtures.bundle only.
            let root = FixtureBundle.url()
            return DataSources(forecast: FixtureForecastSource(root: root), terrain: FixtureTerrainSource(root: root))
        case .live:
            return live(transport: URLSession.shared, cacheDirectory: AppPaths.cacheDirectory)
        }
    }

    /// Network + disk cache. `cacheDirectory` holds `forecast/` and `terrain/`.
    static func live(transport: any HTTPTransport, cacheDirectory: URL,
                     clock: @escaping @Sendable () -> Date = { Date() }) -> DataSources {
        let forecastStore = ForecastStore(client: OpenMeteoClient(transport: transport),
                                          directory: cacheDirectory.appending(path: "forecast", directoryHint: .isDirectory),
                                          clock: clock)
        let terrainStore = TerrainTileStore(transport: transport,
                                            directory: cacheDirectory.appending(path: "terrain", directoryHint: .isDirectory))
        return DataSources(forecast: forecastStore, terrain: terrainStore,
                           forecastStore: forecastStore, terrainStore: terrainStore)
    }
}
