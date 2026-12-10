//
//  RegionTextures.swift
//  LucasInTheWind
//
//  CPU preparation for the GPU overlay (03 §8.1–8.2).
//

import Foundation

/// Downslope vector and slope for every output pixel of a tile range, computed with exactly the
/// §2 maths (central differences, metres per pixel at the row centre). Packed as 4 floats per pixel:
/// (downE, downN, slopeDeg, 0). Pixels whose neighbours fall outside the range have NaN slope (drawn transparent).
struct TerrainField: Sendable {
    /// The largest overlay image side (03 §8.4 memory cap).
    static let maxSide = 2048

    let range: TileRange
    /// Output size; equals the range's pixel size divided by `stride`.
    let width: Int
    let height: Int
    /// Source pixels per output pixel (1 unless the region exceeds `maxSide`).
    let stride: Int
    let packed: [Float]

    /// Output pixel that contains a global pixel, if inside the field.
    func outputPixel(for global: GlobalPixel) -> (x: Int, y: Int)? {
        let x = (global.x - range.origin.x) / stride, y = (global.y - range.origin.y) / stride
        guard (0..<width).contains(x), (0..<height).contains(y) else { return nil }
        return (x, y)
    }

    static func build(mosaic: TerrainMosaic, range: TileRange, maxSide: Int = TerrainField.maxSide) -> TerrainField {
        let fullWidth = range.widthPixels, fullHeight = range.heightPixels
        let stride = max(1, Int((Double(max(fullWidth, fullHeight)) / Double(maxSide)).rounded(.up)))
        let width = fullWidth / stride, height = fullHeight / stride

        // Stitch the range's heights into one array; a missing tile reads as NaN.
        var heights = [Float](repeating: .nan, count: fullWidth * fullHeight)
        for row in 0..<fullHeight {
            let gy = range.origin.y + row
            for column in 0..<fullWidth {
                if let h = try? mosaic.height(gx: range.origin.x + column, gy: gy) {
                    heights[row * fullWidth + column] = Float(h)
                }
            }
        }

        var packed = [Float](repeating: .nan, count: width * height * 4)
        for oy in 0..<height {
            let row = oy * stride
            guard row > 0, row < fullHeight - 1 else { continue }
            let mpp = WebMercator.metresPerPixel(row: range.origin.y + row, zoom: range.zoom)
            for ox in 0..<width {
                let column = ox * stride
                guard column > 0, column < fullWidth - 1 else { continue }
                let east = Double(heights[row * fullWidth + column + 1])
                let west = Double(heights[row * fullWidth + column - 1])
                let north = Double(heights[(row - 1) * fullWidth + column])
                let south = Double(heights[(row + 1) * fullWidth + column])
                let centre = Double(heights[row * fullWidth + column])
                guard !(east.isNaN || west.isNaN || north.isNaN || south.isNaN || centre.isNaN) else { continue }
                let sample = SlopeWindMath.terrain(elevation: centre,
                                                   dhDE: (east - west) / (2 * mpp),
                                                   dhDN: (north - south) / (2 * mpp))
                let i = (oy * width + ox) * 4
                packed[i] = Float(sample.downE)
                packed[i + 1] = Float(sample.downN)
                packed[i + 2] = Float(sample.slopeDeg)
                packed[i + 3] = 0
            }
        }
        return TerrainField(range: range, width: width, height: height, stride: stride, packed: packed)
    }
}

/// Model wind resampled onto a regular grid over a tile range (03 §8.1): (u, v) per point,
/// NaN in both where there's no data (never 0).
struct WindGrid: Sendable {
    static let defaultSize = 128

    let width: Int
    let height: Int
    let uv: [Float]

    /// False when every point is NaN: the hour has no data and no overlay is drawn.
    var hasData: Bool {
        stride(from: 0, to: uv.count, by: 2).contains { !uv[$0].isNaN }
    }

    /// IDW (03 §4) at each grid point's centre, in Web Mercator over the tile range.
    /// Same arithmetic, order and tie-breaking as `SlopeWindMath.idw` (bit-identical results), but each
    /// cell's u/v is computed once per hour instead of once per grid point.
    static func idw(cells: [WindCell], hourIndex: Int, range: TileRange, size: Int = defaultSize) -> WindGrid {
        var lats: [Double] = [], lons: [Double] = [], us: [Double] = [], vs: [Double] = []
        for cell in cells {
            guard let wind = cell.wind(hourIndex: hourIndex, level: .surface10m) else { continue }
            let uv = SlopeWindMath.uv(speed: wind.speed, fromDeg: wind.fromDeg)
            lats.append(cell.lat); lons.append(cell.lon); us.append(uv.u); vs.append(uv.v)
        }
        var uv = [Float](repeating: .nan, count: size * size * 2)
        guard !lats.isEmpty else { return WindGrid(width: size, height: size, uv: uv) }

        let k = SlopeWindMath.idwNeighbours
        var bestDist = [Double](repeating: .infinity, count: k)
        var bestIndex = [Int](repeating: -1, count: k)
        let origin = range.origin
        for j in 0..<size {
            let gy = Double(origin.y) + (Double(j) + 0.5) / Double(size) * Double(range.heightPixels)
            let lat = WebMercator.latitude(globalPixelY: gy, zoom: range.zoom)
            for i in 0..<size {
                let gx = Double(origin.x) + (Double(i) + 0.5) / Double(size) * Double(range.widthPixels)
                let lon = WebMercator.longitude(globalPixelX: gx, zoom: range.zoom)
                for slot in 0..<k { bestDist[slot] = .infinity; bestIndex[slot] = -1 }
                // Cells are visited in order, so "strictly closer" keeps the lower index on ties.
                for c in 0..<lats.count {
                    let d = Equirectangular.km(lat1: lat, lon1: lon, lat2: lats[c], lon2: lons[c])
                    guard d < bestDist[k - 1] else { continue }
                    var slot = k - 1
                    while slot > 0 && d < bestDist[slot - 1] {
                        bestDist[slot] = bestDist[slot - 1]
                        bestIndex[slot] = bestIndex[slot - 1]
                        slot -= 1
                    }
                    bestDist[slot] = d
                    bestIndex[slot] = c
                }
                let out = (j * size + i) * 2
                if bestDist[0] < SlopeWindMath.idwExactMatchKm {
                    uv[out] = Float(us[bestIndex[0]])
                    uv[out + 1] = Float(vs[bestIndex[0]])
                    continue
                }
                var wsum = 0.0, usum = 0.0, vsum = 0.0
                for slot in 0..<k where bestIndex[slot] >= 0 {
                    let w = 1.0 / (bestDist[slot] * bestDist[slot])
                    wsum += w
                    usum += w * us[bestIndex[slot]]
                    vsum += w * vs[bestIndex[slot]]
                }
                uv[out] = Float(usum / wsum)
                uv[out + 1] = Float(vsum / wsum)
            }
        }
        return WindGrid(width: size, height: size, uv: uv)
    }

    /// The same wind everywhere (GPU acceptance tests).
    static func uniform(_ wind: WindVector, size: Int = 4) -> WindGrid {
        WindGrid(width: size, height: size,
                 uv: (0..<(size * size)).flatMap { _ in [Float(wind.u), Float(wind.v)] })
    }

    /// No data anywhere.
    static func empty(size: Int = 4) -> WindGrid {
        WindGrid(width: size, height: size, uv: [Float](repeating: .nan, count: size * size * 2))
    }
}
