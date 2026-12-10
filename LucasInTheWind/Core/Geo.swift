//
//  Geo.swift
//  LucasInTheWind
//
//  Expressions keep the reference implementation's evaluation order so results match it bit for bit.
//

import Foundation

enum Angle {
    static func radians(_ degrees: Double) -> Double { degrees * (Double.pi / 180.0) }
    static func degrees(_ radians: Double) -> Double { radians * (180.0 / Double.pi) }
}

/// Web Mercator in global pixel space (256-px tiles).
enum WebMercator {
    static let tileSize = 256
    static let earthRadius = 6378137.0

    /// Width of the world in pixels at `zoom`.
    static func worldPixels(zoom: Int) -> Double {
        Double(tileSize * (1 << zoom))
    }

    static func globalPixel(lat: Double, lon: Double, zoom: Int) -> (x: Double, y: Double) {
        let n = worldPixels(zoom: zoom)
        let x = (lon + 180.0) / 360.0 * n
        let phi = Angle.radians(lat)
        let y = (1.0 - log(tan(phi) + 1.0 / cos(phi)) / Double.pi) / 2.0 * n
        return (x, y)
    }

    /// Latitude of a (fractional) global pixel row.
    static func latitude(globalPixelY y: Double, zoom: Int) -> Double {
        let n = worldPixels(zoom: zoom)
        return Angle.degrees(atan(sinh(Double.pi * (1.0 - 2.0 * y / n))))
    }

    /// Ground metres per pixel at a latitude.
    static func metresPerPixel(lat: Double, zoom: Int) -> Double {
        cos(Angle.radians(lat)) * 2.0 * Double.pi * earthRadius / worldPixels(zoom: zoom)
    }

    /// Metres per pixel at the centre of a pixel row (03 §2.3).
    static func metresPerPixel(row: Int, zoom: Int) -> Double {
        metresPerPixel(lat: latitude(globalPixelY: Double(row) + 0.5, zoom: zoom), zoom: zoom)
    }
}

/// Equirectangular distances, fine at region scale (< 200 km).
enum Equirectangular {
    /// Kilometres between two points; the cosine uses the mid-latitude of this pair (03 §4).
    static func km(lat1: Double, lon1: Double, lat2: Double, lon2: Double) -> Double {
        let mid = Angle.radians((lat1 + lat2) / 2)
        let dx = (lon2 - lon1) * cos(mid) * 111.320
        let dy = (lat2 - lat1) * 110.574
        return hypot(dx, dy)
    }
}

extension WebMercator {
    /// Longitude of a (fractional) global pixel column.
    static func longitude(globalPixelX x: Double, zoom: Int) -> Double {
        x / worldPixels(zoom: zoom) * 360.0 - 180.0
    }

    /// Longitude of a tile-edge index X (03 §8.4).
    static func tileEdgeLongitude(_ x: Int, zoom: Int) -> Double {
        Double(x) / Double(1 << zoom) * 360.0 - 180.0
    }

    /// Latitude of a tile-edge index Y (03 §8.4).
    static func tileEdgeLatitude(_ y: Int, zoom: Int) -> Double {
        Angle.degrees(atan(sinh(Double.pi * (1.0 - 2.0 * Double(y) / Double(1 << zoom)))))
    }
}

/// The inclusive range of tiles covering a box at one zoom, and its outer boundary.
struct TileRange: Sendable, Hashable {
    let zoom: Int
    let xs: ClosedRange<Int>
    let ys: ClosedRange<Int>

    static func covering(_ box: BoundingBox, zoom: Int) -> TileRange {
        let size = Double(WebMercator.tileSize)
        let nw = WebMercator.globalPixel(lat: box.north, lon: box.west, zoom: zoom)
        let se = WebMercator.globalPixel(lat: box.south, lon: box.east, zoom: zoom)
        return TileRange(zoom: zoom,
                         xs: Int(floor(nw.x / size))...Int(floor(se.x / size)),
                         ys: Int(floor(nw.y / size))...Int(floor(se.y / size)))
    }

    var widthPixels: Int { xs.count * WebMercator.tileSize }
    var heightPixels: Int { ys.count * WebMercator.tileSize }
    /// Global pixel of the range's top-left corner.
    var origin: GlobalPixel { GlobalPixel(x: xs.lowerBound * WebMercator.tileSize, y: ys.lowerBound * WebMercator.tileSize) }

    /// Outer boundary of the stitched tiles: where the overlay image's corners go.
    var north: Double { WebMercator.tileEdgeLatitude(ys.lowerBound, zoom: zoom) }
    var south: Double { WebMercator.tileEdgeLatitude(ys.upperBound + 1, zoom: zoom) }
    var west: Double { WebMercator.tileEdgeLongitude(xs.lowerBound, zoom: zoom) }
    var east: Double { WebMercator.tileEdgeLongitude(xs.upperBound + 1, zoom: zoom) }
}
