//
//  PointForecastTests.swift
//  LucasInTheWindTests
//
//  M4: the point sheet's numbers come from the same IDW path as the map, so they match the goldens.
//

import Foundation
import Testing
@testable import LucasInTheWind

@MainActor
@Suite(.serialized) struct PointForecastTests {

    private func loadedViewModel() async throws -> MapViewModel {
        let sources = DataSources(forecast: FixtureForecastSource(root: ProjectPaths.fixtures),
                                  terrain: FixtureTerrainSource(root: ProjectPaths.fixtures))
        let viewModel = MapViewModel(environment: .fixtures, sources: sources)
        viewModel.prefetchEnabled = false
        await viewModel.load()
        return viewModel
    }

    /// M4 exit test: Bow Summit area, HRDPS, hour 12 equals the golden `up` and `speed`.
    @Test func sheetAtBowSummitHRDPSHour12MatchesTheGolden() async throws {
        let golden = try Golden.load()
        let sample = try #require(golden.samples.first { $0.name == "Bow Summit area" })
        let expected = try #require(sample.wind.first { $0.model == "hrdps" && $0.hourIndex == 12 }?.result)

        let viewModel = try await loadedViewModel()
        let forecast = try await viewModel.pointForecast(lat: sample.lat, lon: sample.lon)
        #expect(forecast.method == .regionIDW)
        let hour = try #require(forecast.hour(.hrdps, at: 12))
        let slope = try #require(hour.slope)
        #expect(abs(slope.up - expected.up) <= 1e-6, "up \(slope.up) vs golden \(expected.up)")
        #expect(abs(hour.speed - expected.speed) <= 1e-6, "speed \(hour.speed) vs golden \(expected.speed)")
        #expect(forecast.times[12] == isoDate("2026-12-10T17:00:00Z"))
    }

    /// Every golden sample, model and hour: the sheet path equals the map/golden path (nil where golden is null).
    @Test func sheetMatchesEveryGoldenWindEntry() async throws {
        let golden = try Golden.load()
        let viewModel = try await loadedViewModel()
        var compared = 0
        for sample in golden.samples {
            let forecast = try await viewModel.pointForecast(lat: sample.lat, lon: sample.lon)
            for entry in sample.wind {
                let model = try #require(ModelID(rawValue: entry.model))
                let hour = forecast.hour(model, at: entry.hourIndex)
                guard let expected = entry.result else {
                    #expect(hour == nil, "\(sample.name) \(model) h\(entry.hourIndex) should be nil")
                    continue
                }
                let slope = try #require(hour?.slope)
                #expect(abs(slope.up - expected.up) <= 1e-6)
                #expect(abs(slope.cross - expected.cross) <= 1e-6)
                #expect(abs(slope.speed - expected.speed) <= 1e-6)
                #expect(slope.kiteMatch == expected.kiteMatch)
                compared += 1
            }
        }
        #expect(compared > 100)
    }

    @Test func agreementUsesEveryModelWithData() async throws {
        let viewModel = try await loadedViewModel()
        let forecast = try await viewModel.pointForecast(lat: 51.708, lon: -116.505)
        #expect(forecast.models == ModelID.allCases)
        #expect(forecast.agreement(at: 0) != .notAvailable)
        // At hour 47 HRDPS has no data; the other three still agree or not, but never "n/a".
        #expect(forecast.hour(.hrdps, at: 47) == nil)
        #expect(forecast.agreement(at: 47) != .notAvailable)
    }

    @Test func pointAPIPathUsesNearestCellSeriesFromNow() async throws {
        let series = try await FixtureForecastSource(root: ProjectPaths.fixtures).point(lat: 51.674, lon: -116.464)
        let forecast = PointForecast.fromPointAPI(lat: 51.674, lon: -116.464, series: series, terrain: nil,
                                                  from: AppEnvironment.fixtureNow)
        #expect(forecast.method == .pointAPI)
        #expect(forecast.times.first == AppEnvironment.fixtureNow)
        #expect(forecast.times.count == 168 - 5)
        // HRDPS ends at 2026-12-12T00:00Z (index 43 from 05:00); later hours are nil, not zero.
        #expect(forecast.hour(.hrdps, at: 43) != nil)
        #expect(forecast.hour(.hrdps, at: 44) == nil)
        // Without terrain there's no slope projection, so no windows and no agreement.
        #expect(forecast.hour(.gdps, at: 0)?.slope == nil)
        #expect(forecast.windows(for: .gdps).isEmpty)
        #expect(forecast.agreement(at: 0) == .notAvailable)
    }

    @Test func windowsAndAllAgreeWindowsFromHourlyFlags() {
        let start = AppEnvironment.fixtureNow
        let times = (0..<6).map { start.addingTimeInterval(Double($0) * 3600) }
        let terrain = TerrainSample(elevation: 2000, slopeDeg: 20, aspectDeg: 90, downE: 1, downN: 0)
        // Wind from the east onto an east-facing slope: kites at 6 m/s, not at 14 m/s.
        func hours(_ speeds: [Double?]) -> [PointHour?] {
            zip(times, speeds).map { time, speed in
                speed.map { s in
                    let wind = SlopeWindMath.uv(speed: s, fromDeg: 90)
                    return PointHour(time: time, wind: wind, fromDeg: 90, gust: nil,
                                     slope: SlopeWindMath.slopeWind(u: wind.u, v: wind.v, terrain: terrain))
                }
            }
        }
        let forecast = PointForecast(lat: 0, lon: 0, terrain: terrain, method: .regionIDW, times: times, series: [
            .hrdps: ModelPointSeries(model: .hrdps, hours: hours([6, 6, 6, 14, 6, 6])),
            .ecmwf: ModelPointSeries(model: .ecmwf, hours: hours([6, 6, 14, 14, nil, 6])),
        ])
        #expect(forecast.windows(for: .hrdps) == [KiteWindow(start: times[0], end: times[2]),
                                                  KiteWindow(start: times[4], end: times[5])])
        #expect(forecast.windows(for: .ecmwf) == [KiteWindow(start: times[0], end: times[1])])
        #expect(forecast.allAgreeWindows == [KiteWindow(start: times[0], end: times[1])])
        #expect(forecast.windows(for: .hrdps).first?.hours == 3)
    }

    @Test func directionAndCompassHelpers() {
        #expect(abs(SlopeWindMath.fromDegrees(SlopeWindMath.uv(speed: 5, fromDeg: 270)) - 270) < 1e-9)
        #expect(abs(SlopeWindMath.fromDegrees(SlopeWindMath.uv(speed: 5, fromDeg: 10)) - 10) < 1e-9)
        #expect(SlopeWindMath.compass8(0) == "N")
        #expect(SlopeWindMath.compass8(13.2) == "N")
        #expect(SlopeWindMath.compass8(61.4) == "NE")
        #expect(SlopeWindMath.compass8(240.3) == "SW")
        #expect(SlopeWindMath.compass8(357.7) == "N")
    }
}
