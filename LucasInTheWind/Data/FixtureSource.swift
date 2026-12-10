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

enum FixtureError: Error, Equatable {
    case bundleMissing
    /// The fixtures only cover the Bow Summit region and its 36 z12 tiles.
    case notInFixtures(String)
}

/// Forecasts from the captured Open-Meteo responses. Makes no network requests.
/// "Now" is `AppEnvironment.fixtureNow`, so `fetchedAt` is the capture time.
struct FixtureForecastSource: ForecastSource {
    /// The `Fixtures.bundle` folder (in the app, or `Handover/Fixtures.bundle` in tests).
    let root: URL?

    private func file(_ name: String) throws -> Data {
        guard let root else { throw FixtureError.bundleMissing }
        return try Data(contentsOf: root.appending(path: "openmeteo/\(name)"))
    }

    func region(_ region: Region, model: ModelID) async throws -> RegionForecast {
        guard region.id == Region.bowSummit.id else { throw FixtureError.notInFixtures(region.id) }
        let grid = try OpenMeteoParser.regionGrid(from: file("region-\(model.openMeteoName).json"))
        return RegionForecast(model: model, region: region, grid: grid,
                              meta: try await runInfo(model), fetchedAt: AppEnvironment.fixtureNow)
    }

    func point(lat: Double, lon: Double) async throws -> [ModelID: PointSeries] {
        guard Region.bowSummit.bounds.contains(lat: lat, lon: lon) else {
            throw FixtureError.notInFixtures("point \(lat), \(lon)")
        }
        return try OpenMeteoParser.pointSeries(from: file("point-bowlake-multimodel.json"))
    }

    func runInfo(_ model: ModelID) async throws -> RunInfo? {
        try OpenMeteoParser.runInfo(from: file("meta-\(model.metaName).json"))
    }
}

/// Terrain tiles from `Fixtures.bundle/terrain/{z}/{x}/{y}.png`. Makes no network requests.
struct FixtureTerrainSource: TerrainSource {
    let root: URL?

    func tile(z: Int, x: Int, y: Int) async throws -> ElevationTile {
        guard let root else { throw FixtureError.bundleMissing }
        let file = root.appending(path: "terrain/\(z)/\(x)/\(y).png")
        guard let data = try? Data(contentsOf: file) else {
            throw FixtureError.notInFixtures("tile \(z)/\(x)/\(y)")
        }
        return try ElevationTile(z: z, x: x, y: y, terrariumPNG: data)
    }
}

extension RegionForecast {
    /// Builds a forecast from a parsed grid, applying the meta-trust rule (02 §A5):
    /// the run time comes from meta.json only if its data end covers the forecast's last hour with data.
    init(model: ModelID, region: Region, grid: OpenMeteoParser.RegionGrid, meta: RunInfo?, fetchedAt: Date) {
        let lastHour = OpenMeteoParser.lastHourWithData(times: grid.times, cells: grid.cells)
        let trusted = meta.map { $0.isTrusted(lastHourWithData: lastHour) } ?? false
        self.init(model: model, region: region, times: grid.times, cells: grid.cells,
                  runInit: trusted ? meta?.initialisation : nil, fetchedAt: fetchedAt)
    }
}
