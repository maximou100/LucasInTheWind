//
//  RenderTests.swift
//  LucasInTheWindTests
//
//  M3 exit test 1: the GPU path agrees with the CPU goldens (03 §8 "GPU acceptance").
//

import CoreGraphics
import Foundation
import Testing
@testable import LucasInTheWind

@Suite(.serialized) struct RenderTests {

    private static func bowField() async throws -> TerrainField {
        let range = TileRange.covering(Region.bowSummit.bounds, zoom: 12)
        let mosaic = try FixtureData.mosaic()
        return TerrainField.build(mosaic: mosaic, range: range)
    }

    @Test func bowSummitTileRangeMatchesTheFixtures() {
        let range = TileRange.covering(Region.bowSummit.bounds, zoom: 12)
        #expect(range.xs == 720...725)
        #expect(range.ys == 1356...1361)
        // The quad is the stitched tiles' outer boundary, which contains the region.
        #expect(range.north > Region.bowSummit.bounds.north && range.south < Region.bowSummit.bounds.south)
        #expect(range.west < Region.bowSummit.bounds.west && range.east > Region.bowSummit.bounds.east)
    }

    @Test func terrainFieldMatchesTheCPUTerrainAtEverySample() async throws {
        let field = try await Self.bowField()
        #expect(field.stride == 1 && field.width == 1536 && field.height == 1536)
        for sample in try Golden.load().samples {
            let pixel = SlopeWindMath.pixel(lat: sample.lat, lon: sample.lon)
            let (x, y) = try #require(field.outputPixel(for: pixel))
            let i = (y * field.width + x) * 4
            #expect(abs(Double(field.packed[i + 2]) - sample.terrain.slopeDeg) < 1e-4, "\(sample.name) slope")
            #expect(abs(Double(field.packed[i]) - sample.terrain.downE) < 1e-5, "\(sample.name) downE")
            #expect(abs(Double(field.packed[i + 1]) - sample.terrain.downN) < 1e-5, "\(sample.name) downN")
        }
        // Outer edge pixels lack a neighbour: invalid (transparent), never clamped.
        #expect(field.packed[2].isNaN)
    }

    /// Uniform winds over the fixture terrain: sign of `up`, flat and kite agree with the goldens
    /// in ≥ 120 of 128 cases, every mismatch sits near a threshold, and ≥ 10 kite-true cases are compared.
    @Test func gpuAcceptanceAgainstUniformWindGoldens() async throws {
        let golden = try Golden.load()
        let field = try await Self.bowField()
        let renderer = try OverlayRenderer()
        try await renderer.setTerrain(field)

        var pixels: [String: (x: Int, y: Int, terrain: Golden.Terrain)] = [:]
        for sample in golden.samples {
            let p = try #require(field.outputPixel(for: SlopeWindMath.pixel(lat: sample.lat, lon: sample.lon)))
            pixels[sample.name] = (p.x, p.y, sample.terrain)
        }

        func sign(_ x: Double) -> Int { x > 0 ? 1 : (x < 0 ? -1 : 0) }
        var agreed = 0, compared = 0, kiteTrueCompared = 0
        var mismatches: [String] = []
        for test in golden.uniformWind {
            let wind = SlopeWindMath.uv(speed: test.speed, fromDeg: test.fromDeg)
            let values = try await renderer.debugValues(.uniform(wind), settings: OverlaySettings())
            let p = try #require(pixels[test.sample])
            let gpu = values[p.y * field.width + p.x]
            let gpuFlat = gpu.z < Float(SlopeWindMath.flatSlopeDeg)
            let expected = test.result
            compared += 1
            if expected.kiteMatch { kiteTrueCompared += 1 }
            if sign(Double(gpu.x)) == sign(expected.up) && gpuFlat == expected.flat && (gpu.w == 1) == expected.kiteMatch {
                agreed += 1
            } else {
                // Allowed only where a threshold is straddled (03 §8).
                let slope = p.terrain.slopeDeg
                let nearSlope = [3.0, 5.0, 30.0].contains { abs(slope - $0) <= 1 }
                let nearOff = expected.offUpslopeDeg.map { abs($0 - 60) <= 2 } ?? false
                let line = "\(test.sample) \(test.speed) m/s from \(test.fromDeg)°: gpu up=\(gpu.x) flat=\(gpuFlat) kite=\(gpu.w)"
                    + " | golden up=\(expected.up) flat=\(expected.flat) kite=\(expected.kiteMatch)"
                mismatches.append(line)
                #expect(nearSlope || nearOff, "mismatch away from any threshold: \(line)")
            }
        }
        print("GPU ACCEPTANCE: \(agreed)/\(compared) agree, kite-true compared \(kiteTrueCompared), mismatches \(mismatches.count)")
        mismatches.forEach { print("GPU MISMATCH: \($0)") }
        #expect(compared == 128)
        #expect(agreed >= 120)
        #expect(kiteTrueCompared >= 10)
    }

    /// An all-NaN wind texture draws nothing: every pixel fully transparent, and no overlay image at all.
    @Test func noDataWindIsFullyTransparent() async throws {
        let renderer = try OverlayRenderer()
        try await renderer.setTerrain(try await Self.bowField())
        let bytes = try await renderer.colorBytes(.empty(), settings: OverlaySettings())
        #expect(bytes.count == 1536 * 1536 * 4)
        #expect(stride(from: 3, to: bytes.count, by: 4).allSatisfy { bytes[$0] == 0 })
        #expect(try await renderer.render(.empty(), settings: OverlaySettings()) == nil)
    }

    /// A partly-missing hour: pixels near NaN grid points are transparent, the rest are drawn.
    @Test func partialNoDataIsTransparentOnlyWhereMissing() async throws {
        let renderer = try OverlayRenderer()
        try await renderer.setTerrain(try await Self.bowField())
        var uv = [Float](repeating: 5, count: 4 * 4 * 2)
        uv[0] = .nan; uv[1] = .nan  // grid point (0, 0) has no data
        let bytes = try await renderer.colorBytes(WindGrid(width: 4, height: 4, uv: uv), settings: OverlaySettings())
        let width = 1536
        let alpha = { (x: Int, y: Int) in bytes[(y * width + x) * 4 + 3] }
        #expect(alpha(10, 10) == 0)          // next to the missing point
        #expect(alpha(1200, 1200) > 0)        // far from it
    }

    /// The grid's fast IDW gives exactly what `SlopeWindMath.idw` gives at every grid point (NaN = nil).
    @Test(arguments: [(ModelID.hrdps, 0), (.hrdps, 47), (.ecmwf, 30)])
    func windGridEqualsPointIDW(model: ModelID, hour: Int) throws {
        let cells = try FixtureData.region(model).cells
        let range = TileRange.covering(Region.bowSummit.bounds, zoom: 12)
        let size = 32
        let grid = WindGrid.idw(cells: cells, hourIndex: hour, range: range, size: size)
        for j in 0..<size {
            let gy = Double(range.origin.y) + (Double(j) + 0.5) / Double(size) * Double(range.heightPixels)
            let lat = WebMercator.latitude(globalPixelY: gy, zoom: 12)
            for i in 0..<size {
                let gx = Double(range.origin.x) + (Double(i) + 0.5) / Double(size) * Double(range.widthPixels)
                let lon = WebMercator.longitude(globalPixelX: gx, zoom: 12)
                let expected = SlopeWindMath.idw(cells: cells, hourIndex: hour, lat: lat, lon: lon)
                let u = grid.uv[(j * size + i) * 2], v = grid.uv[(j * size + i) * 2 + 1]
                if let expected {
                    #expect(u == Float(expected.u) && v == Float(expected.v), "(\(i), \(j))")
                } else {
                    #expect(u.isNaN && v.isNaN, "(\(i), \(j)) should be no data")
                }
            }
        }
        #expect(grid.hasData == (hour != 47 || model != .hrdps))
    }

    @Test func arrowsPointWhereTheWindGoesAndGrowWithSpeed() {
        let west = WindArrow.make(lat: 0, lon: 0, wind: SlopeWindMath.uv(speed: 5, fromDeg: 270))
        #expect(abs(west.bearing - 90) < 1e-9)                       // from the west → points east
        let north = WindArrow.make(lat: 0, lon: 0, wind: SlopeWindMath.uv(speed: 5, fromDeg: 0))
        #expect(abs(north.bearing - 180) < 1e-9)                     // from the north → points south
        let calm = WindArrow.make(lat: 0, lon: 0, wind: WindVector(u: 0.1, v: 0))
        let gale = WindArrow.make(lat: 0, lon: 0, wind: SlopeWindMath.uv(speed: 30, fromDeg: 0))
        #expect(calm.scale < west.scale && west.scale < gale.scale)
        #expect(calm.scale >= 0.45 && gale.scale <= 1.6)
    }

    @Test func gridSamplingMatchesGridPointsAndRespectsMissingData() throws {
        let range = TileRange.covering(Region.bowSummit.bounds, zoom: 12)
        let size = 4
        var uv = (0..<(size * size)).flatMap { [Float($0), Float(-$0)] }
        // Grid point (i, j) centre → its own value.
        func centre(_ i: Int, _ j: Int) -> (lat: Double, lon: Double) {
            let gx = Double(range.origin.x) + (Double(i) + 0.5) / Double(size) * Double(range.widthPixels)
            let gy = Double(range.origin.y) + (Double(j) + 0.5) / Double(size) * Double(range.heightPixels)
            return (WebMercator.latitude(globalPixelY: gy, zoom: 12), WebMercator.longitude(globalPixelX: gx, zoom: 12))
        }
        let grid = WindGrid(width: size, height: size, uv: uv)
        let p = centre(2, 1)
        let sample = try #require(grid.sample(lat: p.lat, lon: p.lon, range: range))
        #expect(abs(sample.u - 6) < 1e-6 && abs(sample.v + 6) < 1e-6)
        #expect(grid.sample(lat: 40, lon: -100, range: range) == nil)   // outside the region

        uv[(1 * size + 2) * 2] = .nan                                    // (2, 1) has no data
        let holed = WindGrid(width: size, height: size, uv: uv)
        #expect(holed.sample(lat: p.lat, lon: p.lon, range: range) == nil)
    }

    @Test func overlayHashDependsOnTheWind() async throws {
        let renderer = try OverlayRenderer()
        try await renderer.setTerrain(try await Self.bowField())
        let a = try #require(try await renderer.render(.uniform(SlopeWindMath.uv(speed: 7, fromDeg: 270)), settings: OverlaySettings()))
        let b = try #require(try await renderer.render(.uniform(SlopeWindMath.uv(speed: 7, fromDeg: 90)), settings: OverlaySettings()))
        let a2 = try #require(try await renderer.render(.uniform(SlopeWindMath.uv(speed: 7, fromDeg: 270)), settings: OverlaySettings()))
        #expect(a.hash != b.hash)
        #expect(a.hash == a2.hash)
        #expect(a.image.width == 1536 && a.image.height == 1536)
    }

    @Test func overlayCacheEvictsLeastRecentlyUsedByBytes() async throws {
        let renderer = try OverlayRenderer()
        try await renderer.setTerrain(try await Self.bowField())
        let image = try #require(try await renderer.render(.uniform(WindVector(u: 1, v: 1)), settings: OverlaySettings()))
        var cache = OverlayCache<Int>(limit: image.byteCount * 2)
        cache.insert(image, for: 1)
        cache.insert(image, for: 2)
        _ = cache.image(for: 1)  // 1 is now the most recent
        cache.insert(image, for: 3)
        #expect(cache.contains(1) && cache.contains(3) && !cache.contains(2))
        #expect(cache.totalBytes <= image.byteCount * 2)
    }
}
