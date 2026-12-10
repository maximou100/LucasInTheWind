//
//  GoldenTests.swift
//  LucasInTheWindTests
//
//  M1 exit test: SlopeWindMath reproduces Handover/golden/golden-v1.json within its tolerances.
//  Never edit the golden file or loosen a tolerance to make these pass; fix the Swift.
//

import Foundation
import Testing
@testable import LucasInTheWind

/// Compares values against the golden file and counts every comparison.
final class Comparator {
    private let tolerances: [String: Double]
    private let defaultTolerance: Double
    private(set) var count = 0
    private(set) var kiteTrueCount = 0

    init(golden: Golden) throws {
        tolerances = golden.tolerances
        defaultTolerance = try #require(golden.tolerances["default"], "golden has no default tolerance")
    }

    /// `golden.tolerances[field]`, falling back to `tolerances.default` (the golden's `tolerances_rule`).
    func tolerance(_ field: String) -> Double {
        tolerances[field] ?? defaultTolerance
    }

    func number(_ got: Double, _ expected: Double, _ field: String, _ context: String,
                sourceLocation: SourceLocation = #_sourceLocation) {
        count += 1
        #expect(abs(got - expected) <= tolerance(field),
                "\(context) · \(field): got \(got), golden \(expected)", sourceLocation: sourceLocation)
    }

    /// Optional numbers must be `nil` exactly where the golden is `null`.
    func number(_ got: Double?, _ expected: Double?, _ field: String, _ context: String,
                sourceLocation: SourceLocation = #_sourceLocation) {
        switch (got, expected) {
        case let (got?, expected?):
            number(got, expected, field, context, sourceLocation: sourceLocation)
        case (nil, nil):
            count += 1
        default:
            count += 1
            Issue.record("\(context) · \(field): got \(String(describing: got)), golden \(String(describing: expected))",
                         sourceLocation: sourceLocation)
        }
    }

    func equal<T: Equatable>(_ got: T, _ expected: T, _ field: String, _ context: String,
                             sourceLocation: SourceLocation = #_sourceLocation) {
        count += 1
        if field == "kite_match", let expected = expected as? Bool, expected { kiteTrueCount += 1 }
        #expect(got == expected, "\(context) · \(field): got \(got), golden \(expected)",
                sourceLocation: sourceLocation)
    }

    func slopeWind(_ got: SlopeWind, _ expected: Golden.SlopeWindResult, _ context: String,
                   sourceLocation: SourceLocation = #_sourceLocation) {
        number(got.u, expected.u, "u", context, sourceLocation: sourceLocation)
        number(got.v, expected.v, "v", context, sourceLocation: sourceLocation)
        number(got.speed, expected.speed, "speed", context, sourceLocation: sourceLocation)
        number(got.up, expected.up, "up", context, sourceLocation: sourceLocation)
        number(got.cross, expected.cross, "cross", context, sourceLocation: sourceLocation)
        number(got.offUpslopeDeg, expected.offUpslopeDeg, "off_upslope_deg", context, sourceLocation: sourceLocation)
        equal(got.flat, expected.flat, "flat", context, sourceLocation: sourceLocation)
        equal(got.kiteMatch, expected.kiteMatch, "kite_match", context, sourceLocation: sourceLocation)
    }
}

@Suite struct GoldenTests {

    // MARK: Sections (each returns nothing; the Comparator counts)

    /// 1. Synthetic planes: sign conventions.
    static func synthetic(_ golden: Golden, _ c: Comparator) {
        for test in golden.synthetic {
            let i = test.input
            let terrain = TerrainSample(elevation: 0, slopeDeg: i.slopeDeg, aspectDeg: nil, downE: i.downE, downN: i.downN)
            let wind = SlopeWindMath.uv(speed: i.speed, fromDeg: i.fromDeg)
            let got = SlopeWindMath.slopeWind(u: wind.u, v: wind.v, terrain: terrain)
            let e = test.expected
            c.number(got.u, e.u, "u", test.name)
            c.number(got.v, e.v, "v", test.name)
            c.number(got.up, e.up, "up", test.name)
            c.number(got.cross, e.cross, "cross", test.name)
            c.equal(got.flat, e.flat, "flat", test.name)
            c.equal(got.kiteMatch, e.kiteMatch, "kite_match", test.name)
        }
    }

    /// 2. Terrain at each sample, decoded from the fixture PNGs by our decoder.
    static func terrain(_ golden: Golden, _ c: Comparator, mosaic: TerrainMosaic) throws {
        for sample in golden.samples {
            let pixel = SlopeWindMath.pixel(lat: sample.lat, lon: sample.lon, zoom: mosaic.zoom)
            let got = try SlopeWindMath.terrain(at: sample.lat, sample.lon, mosaic: mosaic)
            let e = sample.terrain
            c.equal(pixel.x, e.pixel[0], "pixel.x", sample.name)
            c.equal(pixel.y, e.pixel[1], "pixel.y", sample.name)
            c.number(got.elevation, e.elevationM, "elevation_m", sample.name)
            c.number(WebMercator.metresPerPixel(row: pixel.y, zoom: mosaic.zoom), e.metresPerPx, "metres_per_px", sample.name)
            c.number(got.slopeDeg, e.slopeDeg, "slope_deg", sample.name)
            c.number(got.aspectDeg, e.aspectDeg, "aspect_deg", sample.name)
            c.number(got.downE, e.downE, "down_e", sample.name)
            c.number(got.downN, e.downN, "down_n", sample.name)
        }
    }

    /// 3. Real model wind at each sample: our parser + IDW + projection.
    static func wind(_ golden: Golden, _ c: Comparator, mosaic: TerrainMosaic,
                     regions: [ModelID: OpenMeteoParser.RegionGrid]) throws {
        for sample in golden.samples {
            let terrain = try SlopeWindMath.terrain(at: sample.lat, sample.lon, mosaic: mosaic)
            for entry in sample.wind {
                let model = try #require(ModelID(rawValue: entry.model), "unknown model \(entry.model)")
                let grid = try #require(regions[model])
                let context = "\(sample.name) · \(entry.model) · h\(entry.hourIndex)"
                c.equal(grid.times[entry.hourIndex],
                        try OpenMeteoParser.parseTime(entry.timeUtc, utcOffsetSeconds: 0), "time_utc", context)

                let uv = SlopeWindMath.idw(cells: grid.cells, hourIndex: entry.hourIndex, lat: sample.lat, lon: sample.lon)
                switch (uv, entry.result) {
                case let (uv?, expected?):
                    c.slopeWind(SlopeWindMath.slopeWind(u: uv.u, v: uv.v, terrain: terrain), expected, context)
                case (nil, nil):
                    c.equal(true, true, "no data", context)
                case (_?, nil):
                    c.equal("value", "nil", "no data", context)
                case (nil, _?):
                    c.equal("nil", "value", "no data", context)
                }
            }
        }
    }

    /// 4. Uniform wind over real terrain: the only cases that reach kite_match = true.
    static func uniformWind(_ golden: Golden, _ c: Comparator, mosaic: TerrainMosaic) throws {
        var terrains: [String: TerrainSample] = [:]
        for sample in golden.samples {
            terrains[sample.name] = try SlopeWindMath.terrain(at: sample.lat, sample.lon, mosaic: mosaic)
        }
        for test in golden.uniformWind {
            let terrain = try #require(terrains[test.sample])
            let wind = SlopeWindMath.uv(speed: test.speed, fromDeg: test.fromDeg)
            c.slopeWind(SlopeWindMath.slopeWind(u: wind.u, v: wind.v, terrain: terrain), test.result,
                        "\(test.sample) · \(test.speed) m/s from \(test.fromDeg)°")
        }
    }

    /// 5. Agreement, windows and all-agree flags (03 §7).
    static func facts(_ golden: Golden, _ c: Comparator) {
        for test in golden.facts.agreement {
            c.equal(SlopeWindMath.agreement(ups: test.ups, speeds: test.speeds).rawValue, test.expected,
                    "agreement", test.name)
        }
        for test in golden.facts.windows {
            let got = SlopeWindMath.windows(flags: test.flags, minHours: test.minHours)
                .map { [$0.lowerBound, $0.upperBound] }
            c.equal(got, test.expected, "windows", test.name)
        }
        for test in golden.facts.allAgree {
            c.equal(SlopeWindMath.allAgreeFlags(perModelFlags: test.perModelFlags), test.expected,
                    "all_agree", "all_agree")
        }
    }

    // MARK: One test per section

    @Test func constantsMatchTheAppDefaults() throws {
        let k = try Golden.load().constants
        let filter = KiteFilter()
        #expect(k["kite_min_speed"] == filter.minSpeed)
        #expect(k["kite_max_speed"] == filter.maxSpeed)
        #expect(k["kite_min_slope"] == filter.minSlope)
        #expect(k["kite_max_slope"] == filter.maxSlope)
        #expect(k["kite_max_off_upslope"] == filter.maxOffUpslope)
        #expect(k["flat_slope"] == SlopeWindMath.flatSlopeDeg)
        #expect(k["zoom"] == Double(SlopeWindMath.terrainZoom))
        #expect(k["idw_k"] == Double(SlopeWindMath.idwNeighbours))
        #expect(k["idw_power"] == 2)
        #expect(k["R_EARTH"] == WebMercator.earthRadius)
    }

    @Test func syntheticCases() throws {
        let golden = try Golden.load()
        let c = try Comparator(golden: golden)
        Self.synthetic(golden, c)
        #expect(c.count > 0)
    }

    @Test func sampleTerrain() throws {
        let golden = try Golden.load()
        let c = try Comparator(golden: golden)
        try Self.terrain(golden, c, mosaic: FixtureData.mosaic())
        #expect(c.count > 0)
    }

    @Test func sampleWind() throws {
        let golden = try Golden.load()
        let c = try Comparator(golden: golden)
        let regions = try Dictionary(uniqueKeysWithValues: ModelID.allCases.map { ($0, try FixtureData.region($0)) })
        try Self.wind(golden, c, mosaic: FixtureData.mosaic(), regions: regions)
        #expect(c.count > 0)
    }

    @Test func uniformWindCases() throws {
        let golden = try Golden.load()
        let c = try Comparator(golden: golden)
        try Self.uniformWind(golden, c, mosaic: FixtureData.mosaic())
        #expect(c.count > 0)
        #expect(c.kiteTrueCount == golden.coverageCensus["kite_true"])
    }

    @Test func factCases() throws {
        let golden = try Golden.load()
        let c = try Comparator(golden: golden)
        Self.facts(golden, c)
        #expect(c.count > 0)
    }

    /// Runs every section and reports the comparison counts; no section may be empty.
    @Test func comparisonCensus() throws {
        let golden = try Golden.load()
        let mosaic = try FixtureData.mosaic()
        let regions = try Dictionary(uniqueKeysWithValues: ModelID.allCases.map { ($0, try FixtureData.region($0)) })

        let sections: [(String, Comparator)] = try [
            ("synthetic", Comparator(golden: golden)), ("terrain", Comparator(golden: golden)),
            ("wind", Comparator(golden: golden)), ("uniform_wind", Comparator(golden: golden)),
            ("facts", Comparator(golden: golden)),
        ]
        Self.synthetic(golden, sections[0].1)
        try Self.terrain(golden, sections[1].1, mosaic: mosaic)
        try Self.wind(golden, sections[2].1, mosaic: mosaic, regions: regions)
        try Self.uniformWind(golden, sections[3].1, mosaic: mosaic)
        Self.facts(golden, sections[4].1)

        for (name, c) in sections {
            #expect(c.count > 0, "section \(name) ran zero comparisons")
        }
        let total = sections.reduce(0) { $0 + $1.1.count }
        let kiteTrue = sections.reduce(0) { $0 + $1.1.kiteTrueCount }
        let report = sections.map { "\($0.0)=\($0.1.count)" }.joined(separator: " ")
        print("GOLDEN CENSUS: \(report) total=\(total) kite_true=\(kiteTrue)")
        #expect(total > 2_000, "only \(total) comparisons")
        #expect(kiteTrue >= 19, "only \(kiteTrue) kite-true comparisons")
    }
}

/// "Missing is not zero" and the data-source traps.
struct MissingDataTests {

    /// Hour 47 is past the HRDPS horizon: every cell is null and IDW returns nil at every sample.
    @Test func hrdpsHour47IsNilEverywhere() throws {
        let grid = try FixtureData.region(.hrdps)
        #expect(grid.times.count == 48)
        for (index, cell) in grid.cells.enumerated() {
            #expect(cell.speed10[47] == nil, "HRDPS cell \(index) speed at hour 47 is \(String(describing: cell.speed10[47]))")
            #expect(cell.wind(hourIndex: 47, level: .surface10m) == nil)
        }
        let golden = try Golden.load()
        for sample in golden.samples {
            #expect(SlopeWindMath.idw(cells: grid.cells, hourIndex: 47, lat: sample.lat, lon: sample.lon) == nil,
                    "HRDPS hour 47 at \(sample.name) must be nil, not a value")
        }
    }

    /// The `ecmwf_ifs` trap: a model whose direction series is entirely null is unusable.
    @Test(arguments: ModelID.allCases)
    func directionSeriesAreNotEntirelyNull(model: ModelID) throws {
        let grid = try FixtureData.region(model)
        #expect(!grid.cells.isEmpty)
        let dir10 = grid.cells.flatMap(\.dir10)
        let dir700 = grid.cells.flatMap(\.dir700)
        #expect(dir10.contains { $0 != nil }, "\(model.openMeteoName): wind_direction_10m is entirely null")
        #expect(dir700.contains { $0 != nil }, "\(model.openMeteoName): wind_direction_700hPa is entirely null")
    }

    @Test func timeInterpolationIsLinearInUVAndNilAware() {
        let a = WindVector(u: 2, v: -4), b = WindVector(u: 6, v: 0)
        #expect(SlopeWindMath.interpolate(a, b, fraction: 0.25) == WindVector(u: 3, v: -3))
        #expect(SlopeWindMath.interpolate(a, nil, fraction: 0.5) == nil)
        #expect(SlopeWindMath.interpolate(nil, b, fraction: 0.5) == nil)
    }

    @Test func missingNeighbourTileThrowsInsteadOfClamping() throws {
        let mosaic = try FixtureData.mosaic()
        // Leftmost column of tile x = 720: its west neighbour lives in absent tile 719.
        let edge = GlobalPixel(x: 720 * 256, y: 1358 * 256 + 10)
        #expect(throws: TerrainMosaic.MissingTile.self) {
            _ = try SlopeWindMath.terrain(at: edge, mosaic: mosaic)
        }
    }

    @Test func parserAppliesTheUTCOffset() throws {
        let gmt = try OpenMeteoParser.parseTime("2026-12-10T05:00", utcOffsetSeconds: 0)
        let pst = try OpenMeteoParser.parseTime("2026-12-09T21:00", utcOffsetSeconds: -8 * 3600)
        #expect(gmt == AppEnvironment.fixtureNow)
        #expect(pst == gmt)
    }
}
