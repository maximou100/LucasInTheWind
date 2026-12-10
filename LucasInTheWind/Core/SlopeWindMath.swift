//
//  SlopeWindMath.swift
//  LucasInTheWind
//
//  The slope-wind maths (Handover/03 §1–7) as pure functions. The oracle is
//  Handover/golden/golden-v1.json; expressions keep the reference's evaluation order.
//

import Foundation

enum SlopeWindMath {
    /// Default zoom for slope maths (≈ 24 m per pixel at 51° N).
    static let terrainZoom = 12
    /// Below this slope the ground is "flat": up/cross are 0 and nothing kites.
    static let flatSlopeDeg = 3.0
    /// IDW parameters (03 §4).
    static let idwNeighbours = 4
    static let idwExactMatchKm = 1e-6

    // MARK: §1 Conventions

    /// Wind vector from a speed and a meteorological "from" direction.
    static func uv(speed: Double, fromDeg: Double) -> WindVector {
        let t = Angle.radians(fromDeg)
        return WindVector(u: -speed * sin(t), v: -speed * cos(t))
    }

    // MARK: §2 Terrain at a pixel

    /// The global pixel containing a coordinate: `(floor x, floor y)`, no bilinear sampling.
    static func pixel(lat: Double, lon: Double, zoom: Int = terrainZoom) -> GlobalPixel {
        let (x, y) = WebMercator.globalPixel(lat: lat, lon: lon, zoom: zoom)
        return GlobalPixel(x: Int(floor(x)), y: Int(floor(y)))
    }

    /// Elevation, slope, aspect and downslope vector at the pixel containing (lat, lon),
    /// by central differences with its four neighbours. Throws if a neighbour's tile is missing.
    static func terrain(at lat: Double, _ lon: Double, mosaic: TerrainMosaic) throws -> TerrainSample {
        try terrain(at: pixel(lat: lat, lon: lon, zoom: mosaic.zoom), mosaic: mosaic)
    }

    static func terrain(at p: GlobalPixel, mosaic: TerrainMosaic) throws -> TerrainSample {
        let mpp = WebMercator.metresPerPixel(row: p.y, zoom: mosaic.zoom)
        let dhDE = (try mosaic.height(gx: p.x + 1, gy: p.y) - mosaic.height(gx: p.x - 1, gy: p.y)) / (2 * mpp)
        // Image y grows southward, so north is row y − 1.
        let dhDN = (try mosaic.height(gx: p.x, gy: p.y - 1) - mosaic.height(gx: p.x, gy: p.y + 1)) / (2 * mpp)
        return terrain(elevation: try mosaic.height(gx: p.x, gy: p.y), dhDE: dhDE, dhDN: dhDN)
    }

    /// Slope, aspect and downslope vector from a gradient (m/m).
    static func terrain(elevation: Double, dhDE: Double, dhDN: Double) -> TerrainSample {
        let grad = hypot(dhDE, dhDN)
        let slope = Angle.degrees(atan(grad))
        guard grad != 0 else {
            return TerrainSample(elevation: elevation, slopeDeg: slope, aspectDeg: nil, downE: 0, downN: 0)
        }
        let de = -dhDE / grad, dn = -dhDN / grad
        let aspect = (Angle.degrees(atan2(de, dn)) + 360.0).truncatingRemainder(dividingBy: 360.0)
        return TerrainSample(elevation: elevation, slopeDeg: slope, aspectDeg: aspect, downE: de, downN: dn)
    }

    // MARK: §3 Projection onto the slope, §6 kite filter

    static func slopeWind(u: Double, v: Double, terrain: TerrainSample, filter: KiteFilter = KiteFilter()) -> SlopeWind {
        let de = terrain.downE, dn = terrain.downN, slope = terrain.slopeDeg
        let speed = hypot(u, v)
        let up: Double, cross: Double, off: Double?, flat: Bool
        if slope < flatSlopeDeg {
            up = 0
            cross = 0
            off = nil
            flat = true
        } else {
            up = -(u * de + v * dn)
            cross = -u * dn + v * de
            off = speed > 0 ? Angle.degrees(acos(max(-1.0, min(1.0, up / speed)))) : nil
            flat = false
        }
        let kite = !flat
            && filter.minSpeed <= speed && speed <= filter.maxSpeed
            && filter.minSlope <= slope && slope <= filter.maxSlope
            && off.map { $0 <= filter.maxOffUpslope } == true
        return SlopeWind(u: u, v: v, speed: speed, up: up, cross: cross,
                         offUpslopeDeg: off, flat: flat, kiteMatch: kite)
    }

    // MARK: §4 Wind at a point

    /// Inverse-distance weighting of u and v over the 4 nearest cells with data, power 2.
    /// Ties break by cell order. Returns `nil` when no cell has data for the hour (never 0).
    static func idw(cells: [WindCell], hourIndex: Int, lat: Double, lon: Double,
                    level: WindLevel = .surface10m) -> WindVector? {
        typealias Candidate = (dist: Double, index: Int, speed: Double, fromDeg: Double)
        // Keep the k best by (distance, index) without sorting every cell.
        var nearest: [Candidate] = []
        nearest.reserveCapacity(idwNeighbours + 1)
        for (index, cell) in cells.enumerated() {
            guard let wind = cell.wind(hourIndex: hourIndex, level: level) else { continue }
            let candidate = (Equirectangular.km(lat1: lat, lon1: lon, lat2: cell.lat, lon2: cell.lon),
                             index, wind.speed, wind.fromDeg)
            if nearest.count == idwNeighbours, let last = nearest.last,
               (last.dist, last.index) < (candidate.0, candidate.1) {
                continue
            }
            let position = nearest.firstIndex { ($0.dist, $0.index) > (candidate.0, candidate.1) } ?? nearest.count
            nearest.insert(candidate, at: position)
            if nearest.count > idwNeighbours { nearest.removeLast() }
        }
        guard let first = nearest.first else { return nil }
        if first.dist < idwExactMatchKm {
            return uv(speed: first.speed, fromDeg: first.fromDeg)
        }
        var wsum = 0.0, usum = 0.0, vsum = 0.0
        for c in nearest {
            let w = 1.0 / (c.dist * c.dist)
            let wind = uv(speed: c.speed, fromDeg: c.fromDeg)
            wsum += w
            usum += w * wind.u
            vsum += w * wind.v
        }
        return WindVector(u: usum / wsum, v: vsum / wsum)
    }

    // MARK: §5 Time interpolation

    /// Linear in u and v between two bracketing hours; `nil` if either hour has no data.
    static func interpolate(_ a: WindVector?, _ b: WindVector?, fraction t: Double) -> WindVector? {
        guard let a, let b else { return nil }
        return WindVector(u: a.u + (b.u - a.u) * t, v: a.v + (b.v - a.v) * t)
    }

    // MARK: §7 Agreement and kite windows

    /// Agreement for one hour from per-model `up` and speed (`nil` = that model has no data).
    static func agreement(ups: [Double?], speeds: [Double?]) -> Agreement {
        let pairs: [(up: Double, speed: Double)] = zip(ups, speeds).compactMap { up, speed in
            guard let up, let speed else { return nil }
            return (up, speed)
        }
        guard pairs.count >= 2 else { return .notAvailable }
        // Light winds (|up| < 1 m/s) don't vote on the sign.
        let signs = Set(pairs.filter { abs($0.up) >= 1.0 }.map { $0.up > 0 ? 1 : -1 })
        let spreadSpeeds = pairs.map(\.speed)
        let spread = (spreadSpeeds.max() ?? 0) - (spreadSpeeds.min() ?? 0)
        if signs.count > 1 || spread > 6.0 { return .low }
        if spread <= 3.0 { return .high }
        return .medium
    }

    /// Kite windows: maximal runs of ≥ `minHours` consecutive `true`; `nil` (no data) breaks a run.
    static func windows(flags: [Bool?], minHours: Int = 2) -> [ClosedRange<Int>] {
        var result: [ClosedRange<Int>] = []
        var start: Int?
        for (i, flag) in (flags + [nil]).enumerated() {
            if flag == true {
                start = start ?? i
            } else {
                if let s = start, i - s >= minHours { result.append(s...(i - 1)) }
                start = nil
            }
        }
        return result
    }

    /// Per hour: `true` when ≥ 2 models have data and all of them match; `nil` when < 2 have data.
    static func allAgreeFlags(perModelFlags: [[Bool?]]) -> [Bool?] {
        let hours = perModelFlags.map(\.count).min() ?? 0
        return (0..<hours).map { hour in
            let have = perModelFlags.compactMap { $0[hour] }
            return have.count < 2 ? nil : have.allSatisfy { $0 }
        }
    }
}
