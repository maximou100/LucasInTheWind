//
//  DataLayerTests.swift
//  LucasInTheWindTests
//
//  M2: URL builders, parsers on every fixture, the meta-trust rule and the fixture sources.
//

import Foundation
import Testing
@testable import LucasInTheWind

struct URLBuilderTests {

    @Test(arguments: [
        (ModelID.hrdps, "51.5200,-116.6980,51.8300,-116.2020", "gem_hrdps_continental", 48),
        (ModelID.rdps, "51.4300,-116.8420,51.9200,-116.0580", "gem_regional", 84),
        (ModelID.gdps, "51.3500,-116.9700,52.0000,-115.9300", "gem_global", 120),
        (ModelID.ecmwf, "51.2500,-117.1300,52.1000,-115.7700", "ecmwf_ifs025", 120),
    ])
    func regionURL(model: ModelID, bbox: String, name: String, hours: Int) {
        let expected = "https://api.open-meteo.com/v1/forecast"
            + "?bounding_box=\(bbox)"
            + "&hourly=wind_speed_10m,wind_direction_10m,wind_gusts_10m,wind_speed_700hPa,wind_direction_700hPa"
            + "&models=\(name)&forecast_hours=\(hours)&wind_speed_unit=ms&timezone=GMT&cell_selection=nearest"
        #expect(OpenMeteoRequests.regionURL(.bowSummit, model: model).absoluteString == expected)
    }

    @Test func pointURL() {
        let expected = "https://api.open-meteo.com/v1/forecast?latitude=51.6740&longitude=-116.4640"
            + "&hourly=wind_speed_10m,wind_direction_10m,wind_gusts_10m,wind_speed_700hPa,wind_direction_700hPa,"
            + "temperature_2m,cloud_cover,snowfall"
            + "&models=gem_hrdps_continental,gem_regional,gem_global,ecmwf_ifs025"
            + "&forecast_days=7&wind_speed_unit=ms&timezone=GMT"
        #expect(OpenMeteoRequests.pointURL(lat: 51.674, lon: -116.464).absoluteString == expected)
    }

    @Test func metaURLs() {
        #expect(OpenMeteoRequests.metaURL(.hrdps).absoluteString
                == "https://api.open-meteo.com/data/cmc_gem_hrdps/static/meta.json")
        #expect(OpenMeteoRequests.metaURL(.rdps).absoluteString
                == "https://api.open-meteo.com/data/cmc_gem_rdps/static/meta.json")
        #expect(OpenMeteoRequests.metaURL(.gdps).absoluteString
                == "https://api.open-meteo.com/data/cmc_gem_gdps/static/meta.json")
        #expect(OpenMeteoRequests.metaURL(.ecmwf).absoluteString
                == "https://api.open-meteo.com/data/ecmwf_ifs025/static/meta.json")
    }

    @Test func terrainURL() {
        #expect(TerrainTileRequests.url(z: 12, x: 720, y: 1356).absoluteString
                == "https://s3.amazonaws.com/elevation-tiles-prod/terrarium/12/720/1356.png")
    }

    @Test func coordinatesNeverPrintNegativeZero() {
        #expect(OpenMeteoRequests.coordinate(-0.00001) == "0.0000")
        #expect(OpenMeteoRequests.coordinate(-116.46) == "-116.4600")
    }
}

struct ParserTests {
    private func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: ProjectPaths.fixtures.appending(path: "openmeteo/\(name)"))
    }

    @Test(arguments: [(ModelID.hrdps, 196), (.rdps, 30), (.gdps, 35), (.ecmwf, 18)])
    func regionFixture(model: ModelID, cells: Int) throws {
        let grid = try OpenMeteoParser.regionGrid(from: fixture("region-\(model.openMeteoName).json"))
        #expect(grid.cells.count == cells)
        #expect(grid.times.count == 48)
        #expect(grid.times.first == AppEnvironment.fixtureNow)
        #expect(grid.times.last == isoDate("2026-12-12T04:00:00Z"))
        // Every cell has data in the first hour.
        #expect(grid.cells.allSatisfy { $0.wind(hourIndex: 0, level: .surface10m) != nil })
    }

    @Test func hrdpsLastFourHoursAreNilNotZero() throws {
        let grid = try OpenMeteoParser.regionGrid(from: fixture("region-gem_hrdps_continental.json"))
        for cell in grid.cells {
            #expect(cell.speed10[43] != nil)
            #expect(cell.speed10[44...].allSatisfy { $0 == nil })
        }
        #expect(OpenMeteoParser.lastHourWithData(times: grid.times, cells: grid.cells) == isoDate("2026-12-12T00:00:00Z"))
    }

    @Test func pointFixtureParsesEveryModelBySuffix() throws {
        let series = try OpenMeteoParser.pointSeries(from: fixture("point-bowlake-multimodel.json"))
        #expect(Set(series.keys) == Set(ModelID.allCases))
        // Data ends at each model's horizon; after it the series are nil, not 0.
        let lastIndexWithData: [ModelID: Int] = [.hrdps: 48, .rdps: 84, .gdps: 167, .ecmwf: 167]
        for (model, s) in series {
            #expect(s.times.count == 168)
            #expect(s.times.first == isoDate("2026-12-10T00:00:00Z"))
            #expect(s.times.last == isoDate("2026-12-16T23:00:00Z"))
            for values in [s.speed10, s.dir10, s.gust10, s.speed700, s.dir700, s.temperature2m, s.cloudCover, s.snowfall] {
                #expect(values.count == 168)
            }
            let last = try #require(lastIndexWithData[model])
            #expect(s.speed10.lastIndex { $0 != nil } == last, "\(model)")
            #expect(s.speed10[(last + 1)...].allSatisfy { $0 == nil })
            #expect(s.temperature2m.contains { $0 != nil }, "\(model) has no temperature")
        }
    }

    @Test func metaFixturesParse() throws {
        let hrdps = try OpenMeteoParser.runInfo(from: fixture("meta-cmc_gem_hrdps.json"))
        #expect(hrdps.initialisation == isoDate("2026-12-10T00:00:00Z"))
        #expect(hrdps.availability == isoDate("2026-12-10T04:26:21Z"))
        #expect(hrdps.dataEnd == isoDate("2026-12-12T01:00:00Z"))
        #expect(hrdps.updateInterval == 21600)
        for meta in ["cmc_gem_rdps", "cmc_gem_gdps", "ecmwf_ifs025"] {
            _ = try OpenMeteoParser.runInfo(from: fixture("meta-\(meta).json"))
        }
    }

    @Test func apiErrorBodyIsRecognised() {
        let error = Data(#"{"error":true,"reason":"Cannot initialize WeatherVariable from invalid String value"}"#.utf8)
        #expect(OpenMeteoParser.apiErrorReason(in: error) == "Cannot initialize WeatherVariable from invalid String value")
        #expect(OpenMeteoParser.apiErrorReason(in: Data(#"{"latitude":51.6}"#.utf8)) == nil)
        #expect(OpenMeteoParser.apiErrorReason(in: Data("[]".utf8)) == nil)
    }

    /// A bad cell inside an array names the failing field, not a generic "isn't in the correct format".
    @Test func unreadableRegionSaysWhatFailed() throws {
        let good = #"{"latitude":51.6,"longitude":-116.5,"elevation":2000,"utc_offset_seconds":0,"hourly":{"time":["2026-12-10T00:00"],"wind_speed_10m":[1],"wind_direction_10m":[2],"wind_gusts_10m":[3],"wind_speed_700hPa":[4],"wind_direction_700hPa":[5]}}"#
        let badCell = good.replacingOccurrences(of: #""elevation":2000"#, with: #""elevation":null"#)
        let array = Data("[\(good),\(badCell)]".utf8)
        #expect(throws: OpenMeteoParser.ParseError.unreadable(detail: "null value at [1].elevation (\(ByteCountFormatter.string(fromByteCount: Int64(array.count), countStyle: .file)))")) {
            try OpenMeteoParser.regionGrid(from: array)
        }

        let html = Data("<html><body>Sign in to Wi-Fi</body></html>".utf8)
        do {
            _ = try OpenMeteoParser.regionGrid(from: html)
            Issue.record("HTML should not parse")
        } catch {
            #expect(error.localizedDescription.contains("not JSON"))
            #expect(error.localizedDescription.contains("<html><body>Sign in"))
        }

        // Out of the model's domain: an empty 200 body (seen live for HRDPS over San Francisco) or no cells.
        #expect(throws: OpenMeteoParser.ParseError.noCells) { try OpenMeteoParser.regionGrid(from: Data()) }
        #expect(throws: OpenMeteoParser.ParseError.noCells) { try OpenMeteoParser.regionGrid(from: Data("[]".utf8)) }
        #expect(OpenMeteoParser.ParseError.noCells.localizedDescription.contains("doesn’t cover this area"))

        #expect(try OpenMeteoParser.regionGrid(from: Data("[\(good)]".utf8)).cells.count == 1)
        #expect(try OpenMeteoParser.regionGrid(from: Data(good.utf8)).cells.count == 1)
    }

    @Test func dataErrorsReadAsSentences() {
        #expect(OpenMeteoError.rateLimited.localizedDescription.contains("rate limit"))
        #expect(OpenMeteoError.api(reason: "Hourly API request limit exceeded.").localizedDescription
                == "Open-Meteo: Hourly API request limit exceeded.")
        #expect(ForecastStore.StoreError.budgetExhausted(used: 7990, cost: 400).localizedDescription.contains("budget"))
    }
}

struct MetaTrustTests {

    /// 02 §A5: HRDPS and ECMWF metas are current; RDPS and GDPS metas are frozen at May 2026.
    @Test(arguments: [(ModelID.hrdps, true), (.rdps, false), (.gdps, false), (.ecmwf, true)])
    func fixtureMetaTrust(model: ModelID, trusted: Bool) async throws {
        let source = FixtureForecastSource(root: ProjectPaths.fixtures)
        let forecast = try await source.region(.bowSummit, model: model)
        let meta = try #require(try await source.runInfo(model))
        #expect((forecast.runInit != nil) == trusted)
        if trusted { #expect(forecast.runInit == meta.initialisation) }
        #expect(forecast.fetchedAt == AppEnvironment.fixtureNow)
    }

    @Test func trustRuleBoundary() {
        let meta = RunInfo(initialisation: .distantPast, availability: .distantPast,
                           dataEnd: isoDate("2026-12-12T00:00:00Z"), updateInterval: 21600)
        #expect(meta.isTrusted(lastHourWithData: isoDate("2026-12-12T00:00:00Z")))
        #expect(!meta.isTrusted(lastHourWithData: isoDate("2026-12-12T01:00:00Z")))
        #expect(!meta.isTrusted(lastHourWithData: nil))
    }
}

struct FixtureSourceTests {

    @Test func fixtureRegionOnlyCoversBowSummit() async throws {
        let source = FixtureForecastSource(root: ProjectPaths.fixtures)
        let elsewhere = Region(id: "rogers-pass", name: "Rogers Pass",
                               bounds: BoundingBox(south: 51.2, west: -117.6, north: 51.4, east: -117.4))
        await #expect(throws: FixtureError.notInFixtures("rogers-pass")) {
            _ = try await source.region(elsewhere, model: .hrdps)
        }
        await #expect(throws: FixtureError.bundleMissing) {
            _ = try await FixtureForecastSource(root: nil).region(.bowSummit, model: .hrdps)
        }
    }

    @Test func fixturePointInsideTheRegion() async throws {
        let source = FixtureForecastSource(root: ProjectPaths.fixtures)
        #expect(try await source.point(lat: 51.674, lon: -116.464).count == 4)
        await #expect(throws: FixtureError.self) { _ = try await source.point(lat: 49.0, lon: -123.0) }
    }

    @Test func fixtureTerrainBuildsTheWholeMosaic() async throws {
        let source = FixtureTerrainSource(root: ProjectPaths.fixtures)
        let mosaic = try await source.mosaic(zoom: 12, xs: 720...725, ys: 1356...1361)
        #expect(mosaic.tileCount == 36)
        let bowLake = try SlopeWindMath.terrain(at: 51.674, -116.464, mosaic: mosaic)
        #expect(bowLake.elevation == 1958)
        await #expect(throws: FixtureError.notInFixtures("tile 12/719/1356")) {
            _ = try await source.tile(z: 12, x: 719, y: 1356)
        }
    }

    /// The pre-fetch budget estimate stays close to the measured fixture cell counts.
    @Test(arguments: [(ModelID.hrdps, 196), (.rdps, 30), (.gdps, 35), (.ecmwf, 18)])
    func cellEstimateIsConservativeButClose(model: ModelID, actual: Int) {
        let estimate = ForecastStore.estimatedCells(.bowSummit, model: model)
        #expect(estimate >= actual, "\(model): estimate \(estimate) < actual \(actual)")
        #expect(Double(estimate) <= Double(actual) * 1.3, "\(model): estimate \(estimate) ≫ actual \(actual)")
    }
}
